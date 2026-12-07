// Outgoing mail settings for the whole installation (B5, MERCURY layer).
//
// One JSON file, written only through Settings → Mail by an instance admin
// (MIKE_ADMIN_EMAILS). It lives on its own volume rather than in Postgres so
// the feature adds no table to schema.sql, the migration manifest or the
// ledger, which upstream rewrites on every release. The SMTP password is
// encrypted with AES-256-GCM under a key derived from
// USER_API_KEYS_ENCRYPTION_SECRET (the BYOK secret), with its own salt.
//
// No file means "not configured": the relay (mail.relay.ts) then hands mail
// to the local catcher (Mailpit), exactly as before this feature existed.
import crypto from "node:crypto";
import { promises as fs } from "node:fs";
import { isIP } from "node:net";
import path from "node:path";
import { z } from "zod";

export type MailSecurity = "starttls" | "tls";

type SealedSecret = { ciphertext: string; iv: string; tag: string };

export type StoredMailSettings = {
    version: 1;
    host: string;
    port: number;
    security: MailSecurity;
    username: string;
    fromAddress: string;
    fromName: string;
    password: SealedSecret | null;
    updatedBy: string;
    updatedAt: string;
};

/** What the API returns: never the password, only whether one is saved. */
export type PublicMailSettings = Omit<
    StoredMailSettings,
    "password" | "version"
> & { passwordSet: boolean };

export class MailSettingsError extends Error {
    constructor(message: string) {
        super(message);
        this.name = "MailSettingsError";
    }
}

export function mailSettingsPath(): string {
    return (
        process.env.MAIL_SETTINGS_PATH?.trim() ||
        "/var/lib/mike-mail/settings.json"
    );
}

// CR or LF in any value could inject SMTP or header lines.
const noLineBreaks = (value: string) => !/[\r\n]/.test(value);
const HOSTNAME =
    /^(?=.{1,253}$)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$/i;
// Submission and relay ports only, so the test button cannot probe other services (roaster r8).
export const MAIL_PORTS = [25, 465, 587, 2525] as const;

/**
 * A public mail host: a dotted name, never an IP literal, a single label (a
 * Compose service such as `postgres`) or a local suffix. Admin-only, but the
 * test button reports connection results, so internal hosts stay out of reach.
 */
export function isAllowedMailHost(host: string): boolean {
    const h = host.toLowerCase();
    if (!HOSTNAME.test(h) || isIP(h)) return false;
    if (!h.includes(".")) return false;
    return !/\.(local|localhost|internal|lan|home|arpa)$/.test(h);
}

export const mailSettingsInput = z
    .object({
        host: z
            .string()
            .trim()
            .refine(isAllowedMailHost, "Enter a public host name such as mail.example.com."),
        port: z.coerce
            .number()
            .int()
            .refine(
                (v) => (MAIL_PORTS as readonly number[]).includes(v),
                `Use port ${MAIL_PORTS.join(", ")}.`,
            ),
        security: z.enum(["starttls", "tls"]),
        username: z.string().trim().max(320).refine(noLineBreaks).default(""),
        // Omitted or empty: keep the saved password. clearPassword removes it.
        password: z.string().max(1024).refine(noLineBreaks).optional(),
        clearPassword: z.boolean().optional(),
        fromAddress: z.string().trim().pipe(z.email("Enter a valid sender address.")),
        fromName: z
            .string()
            .trim()
            .max(100)
            .refine(noLineBreaks)
            .default("Mike"),
    })
    .strict();

export type MailSettingsInput = z.infer<typeof mailSettingsInput>;

const sealedSecret = z.object({
    ciphertext: z.string(),
    iv: z.string(),
    tag: z.string(),
});
const storedShape = z.object({
    version: z.literal(1),
    host: z.string(),
    port: z.number().int(),
    security: z.enum(["starttls", "tls"]),
    username: z.string(),
    fromAddress: z.string(),
    fromName: z.string(),
    password: sealedSecret.nullable(),
    updatedBy: z.string(),
    updatedAt: z.string(),
});

const KEY_SALT = "mike-mail-settings-v1";
let cachedKey: { secret: string; key: Buffer } | null = null;

function encryptionKey(): Buffer {
    const secret = process.env.USER_API_KEYS_ENCRYPTION_SECRET;
    if (!secret) {
        throw new MailSettingsError(
            "USER_API_KEYS_ENCRYPTION_SECRET is not configured",
        );
    }
    if (cachedKey?.secret !== secret) {
        cachedKey = { secret, key: crypto.scryptSync(secret, KEY_SALT, 32) };
    }
    return cachedKey.key;
}

export function sealSecret(value: string): SealedSecret {
    const iv = crypto.randomBytes(12);
    const cipher = crypto.createCipheriv("aes-256-gcm", encryptionKey(), iv);
    const ciphertext = Buffer.concat([
        cipher.update(value, "utf8"),
        cipher.final(),
    ]);
    return {
        ciphertext: ciphertext.toString("base64"),
        iv: iv.toString("base64"),
        tag: cipher.getAuthTag().toString("base64"),
    };
}

export function openSecret(sealed: SealedSecret): string {
    try {
        const decipher = crypto.createDecipheriv(
            "aes-256-gcm",
            encryptionKey(),
            Buffer.from(sealed.iv, "base64"),
        );
        decipher.setAuthTag(Buffer.from(sealed.tag, "base64"));
        return Buffer.concat([
            decipher.update(Buffer.from(sealed.ciphertext, "base64")),
            decipher.final(),
        ]).toString("utf8");
    } catch {
        // Wrong key (the secret was rotated) or a damaged file.
        throw new MailSettingsError(
            "The saved SMTP password cannot be decrypted; enter it again in Settings → Mail.",
        );
    }
}

/** Saved settings, or null when none are saved. Throws on a damaged file. */
export async function loadMailSettings(): Promise<StoredMailSettings | null> {
    let text: string;
    try {
        text = await fs.readFile(mailSettingsPath(), "utf8");
    } catch (err) {
        if ((err as NodeJS.ErrnoException).code === "ENOENT") return null;
        throw err;
    }
    let json: unknown;
    try {
        json = JSON.parse(text);
    } catch {
        json = null;
    }
    const parsed = storedShape.safeParse(json);
    if (!parsed.success) {
        throw new MailSettingsError(
            "The saved mail settings are unreadable; save them again in Settings → Mail.",
        );
    }
    return parsed.data;
}

export function publicMailSettings(
    settings: StoredMailSettings,
): PublicMailSettings {
    const { password, version: _version, ...rest } = settings;
    return { ...rest, passwordSet: password !== null };
}

export async function saveMailSettings(
    input: MailSettingsInput,
    updatedBy: string,
): Promise<StoredMailSettings> {
    const previous = await loadMailSettings().catch(() => null);
    const host = input.host.toLowerCase();
    let password: SealedSecret | null = previous?.password ?? null;
    // A saved password is only ever sent to the host and user it was entered
    // for: moving it elsewhere needs the password typed again (roaster r8).
    if (
        password &&
        !input.password &&
        !input.clearPassword &&
        input.username &&
        (previous?.host !== host || previous?.username !== input.username)
    ) {
        throw new MailSettingsError(
            "Enter the password again: the host or username changed.",
        );
    }
    if (input.clearPassword) password = null;
    if (input.password) password = sealSecret(input.password);
    // No username: no authentication, so nothing to keep.
    if (!input.username) {
        if (input.password) {
            throw new MailSettingsError("A password needs a username.");
        }
        password = null;
    }
    const next: StoredMailSettings = {
        version: 1,
        host,
        port: input.port,
        security: input.security,
        username: input.username,
        fromAddress: input.fromAddress,
        fromName: input.fromName,
        password,
        updatedBy,
        updatedAt: new Date().toISOString(),
    };
    const file = mailSettingsPath();
    await fs.mkdir(path.dirname(file), { recursive: true, mode: 0o700 });
    const tmp = `${file}.tmp-${process.pid}-${crypto.randomUUID()}`;
    await fs.writeFile(tmp, `${JSON.stringify(next, null, 2)}\n`, {
        mode: 0o600,
    });
    await fs.rename(tmp, file);
    return next;
}

export async function clearMailSettings(): Promise<void> {
    await fs.rm(mailSettingsPath(), { force: true });
}

/** Instance admins: MIKE_ADMIN_EMAILS, comma-separated, matched on confirmed emails. */
export function isInstanceAdmin(email: unknown): boolean {
    if (typeof email !== "string" || !email) return false;
    const admins = (process.env.MIKE_ADMIN_EMAILS ?? "")
        .split(",")
        .map((value) => value.trim().toLowerCase())
        .filter(Boolean);
    return admins.includes(email.toLowerCase());
}
