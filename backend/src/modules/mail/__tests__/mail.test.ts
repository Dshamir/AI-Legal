import { mkdtempSync, rmSync, statSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import type { AddressInfo } from "node:net";
import nodemailer from "nodemailer";
import { SMTPServer } from "smtp-server";
import { afterAll, afterEach, beforeEach, describe, expect, it } from "vitest";
import {
    MailSettingsError,
    type MailSettingsInput,
    clearMailSettings,
    isInstanceAdmin,
    loadMailSettings,
    mailSettingsInput,
    openSecret,
    publicMailSettings,
    saveMailSettings,
    sealSecret,
} from "../mail.settings";
import {
    createMailRelay,
    formatMailbox,
    rewriteFrom,
    transportOptions,
} from "../mail.relay";

const ENV_KEYS = [
    "MAIL_SETTINGS_PATH",
    "USER_API_KEYS_ENCRYPTION_SECRET",
    "MIKE_ADMIN_EMAILS",
    "MAIL_RELAY_FALLBACK",
    "MAIL_RELAY_ALLOWED_HOSTS",
    "NODE_TLS_REJECT_UNAUTHORIZED",
] as const;
const savedEnv = Object.fromEntries(ENV_KEYS.map((k) => [k, process.env[k]]));
let dir: string;

beforeEach(() => {
    dir = mkdtempSync(path.join(tmpdir(), "mike-mail-"));
    process.env.MAIL_SETTINGS_PATH = path.join(dir, "sub", "settings.json");
    process.env.USER_API_KEYS_ENCRYPTION_SECRET = "a".repeat(64);
    delete process.env.MAIL_RELAY_FALLBACK;
    // The relay fails closed; tests connect from loopback.
    process.env.MAIL_RELAY_ALLOWED_HOSTS = "127.0.0.1";
});

afterEach(() => {
    rmSync(dir, { recursive: true, force: true });
    for (const key of ENV_KEYS) {
        if (savedEnv[key] === undefined) delete process.env[key];
        else process.env[key] = savedEnv[key];
    }
});

const VALID = {
    host: "mail.example.com",
    port: 587,
    security: "starttls" as const,
    username: "mike@example.com",
    password: "s3cret-pass",
    fromAddress: "mike@example.com",
    fromName: "Mike",
};

describe("mail settings", () => {
    it("seals and opens a secret, and refuses it under another key", () => {
        const sealed = sealSecret("hunter2");
        expect(sealed.ciphertext).not.toContain("hunter2");
        expect(openSecret(sealed)).toBe("hunter2");
        process.env.USER_API_KEYS_ENCRYPTION_SECRET = "b".repeat(64);
        expect(() => openSecret(sealed)).toThrow(MailSettingsError);
    });

    it("validates input and refuses line breaks that could inject headers", () => {
        expect(mailSettingsInput.safeParse(VALID).success).toBe(true);
        for (const bad of [
            { ...VALID, host: "mail example.com" },
            { ...VALID, host: "-bad.example.com" },
            { ...VALID, host: "postgres" },
            { ...VALID, host: "localhost" },
            { ...VALID, host: "127.0.0.1" },
            { ...VALID, host: "169.254.169.254" },
            { ...VALID, host: "relay.internal" },
            { ...VALID, port: 0 },
            { ...VALID, port: 5432 },
            { ...VALID, security: "none" },
            { ...VALID, fromAddress: "not-an-address" },
            { ...VALID, fromName: "Mike\r\nBcc: x@example.com" },
            { ...VALID, username: "a\nb" },
            { ...VALID, extra: true },
        ]) {
            expect(mailSettingsInput.safeParse(bad).success).toBe(false);
        }
    });

    it("saves with mode 600, keeps the password when omitted, never returns it", async () => {
        expect(await loadMailSettings()).toBeNull();
        await saveMailSettings(mailSettingsInput.parse(VALID), "admin@example.com");
        const file = process.env.MAIL_SETTINGS_PATH as string;
        expect(statSync(file).mode & 0o777).toBe(0o600);
        expect(readFileSync(file, "utf8")).not.toContain("s3cret-pass");

        const { password: _omit, ...withoutPassword } = VALID;
        await saveMailSettings(
            mailSettingsInput.parse({ ...withoutPassword, port: 465, security: "tls" }),
            "admin@example.com",
        );
        const loaded = await loadMailSettings();
        expect(loaded?.port).toBe(465);
        expect(loaded?.password && openSecret(loaded.password)).toBe("s3cret-pass");

        const shown = publicMailSettings(loaded!);
        expect(shown.passwordSet).toBe(true);
        expect(JSON.stringify(shown)).not.toContain("ciphertext");
        expect(shown).not.toHaveProperty("password");

        await saveMailSettings(
            mailSettingsInput.parse({ ...withoutPassword, clearPassword: true }),
            "admin@example.com",
        );
        expect((await loadMailSettings())?.password).toBeNull();

        await clearMailSettings();
        expect(await loadMailSettings()).toBeNull();
    });

    it("never moves a saved password to another host or user without re-entry", async () => {
        await saveMailSettings(mailSettingsInput.parse(VALID), "admin@example.com");
        const { password: _omit, ...noPassword } = VALID;
        for (const change of [{ host: "evil.example.net" }, { username: "other@example.com" }]) {
            await expect(
                saveMailSettings(mailSettingsInput.parse({ ...noPassword, ...change }), "admin@example.com"),
            ).rejects.toThrow(/Enter the password again/);
        }
        await saveMailSettings(
            mailSettingsInput.parse({ ...VALID, host: "smtp.example.net", password: "new-pass" }),
            "admin@example.com",
        );
        const moved = await loadMailSettings();
        expect(moved?.host).toBe("smtp.example.net");
        expect(moved?.password && openSecret(moved.password)).toBe("new-pass");
    });

    it("drops the saved password when the username is cleared", async () => {
        await saveMailSettings(mailSettingsInput.parse(VALID), "admin@example.com");
        const { password: _omit, ...noPassword } = VALID;
        await saveMailSettings(mailSettingsInput.parse({ ...noPassword, username: "" }), "admin@example.com");
        expect((await loadMailSettings())?.password).toBeNull();
    });

    it("refuses a password without a username", async () => {
        await expect(
            saveMailSettings(
                mailSettingsInput.parse({ ...VALID, username: "" }),
                "admin@example.com",
            ),
        ).rejects.toThrow(MailSettingsError);
    });

    it("reports a damaged file instead of silently falling back", async () => {
        await saveMailSettings(mailSettingsInput.parse(VALID), "admin@example.com");
        for (const damaged of ['{"version":1}', "", "not json"]) {
            writeFileSync(process.env.MAIL_SETTINGS_PATH as string, damaged);
            await expect(loadMailSettings()).rejects.toThrow(MailSettingsError);
        }
    });

    it("recognises instance admins case-insensitively and nobody when unset", () => {
        delete process.env.MIKE_ADMIN_EMAILS;
        expect(isInstanceAdmin("admin@example.com")).toBe(false);
        process.env.MIKE_ADMIN_EMAILS = " Admin@Example.com , other@example.com";
        expect(isInstanceAdmin("admin@example.com")).toBe(true);
        expect(isInstanceAdmin("ADMIN@example.com")).toBe(true);
        expect(isInstanceAdmin("someone@example.com")).toBe(false);
        expect(isInstanceAdmin("")).toBe(false);
        expect(isInstanceAdmin(undefined)).toBe(false);
    });
});

describe("message rewriting", () => {
    it("replaces From (folded) and Sender, keeps the rest and the body", () => {
        const raw = Buffer.from(
            [
                "To: user@example.com",
                "From: Mike",
                " <admin@mike.local>",
                "Sender: admin@mike.local",
                "Subject: Reset your password",
                "",
                "From: this body line stays",
                "",
            ].join("\r\n"),
        );
        const out = rewriteFrom(raw, formatMailbox("Mike", "mike@example.com")).toString();
        const [head, body] = out.split("\r\n\r\n");
        const lines = head.split("\r\n");
        expect(lines[0]).toBe('From: "Mike" <mike@example.com>');
        expect(lines[1]).toMatch(/^Message-ID: <[0-9a-f-]{36}@example\.com>$/);
        expect(lines.slice(2)).toEqual(["To: user@example.com", "Subject: Reset your password"]);
        expect(body).toBe("From: this body line stays\r\n");
    });

    it("handles bare-LF messages and encodes non-ASCII names", () => {
        const out = rewriteFrom(Buffer.from("From: a@b.c\nMessage-Id: <x@y>\nSubject: x\n\nbody"), "<m@e.com>");
        expect(out.toString()).toBe("From: <m@e.com>\nMessage-Id: <x@y>\nSubject: x\n\nbody");
        expect(formatMailbox('Ma"ke', "m@e.com")).toBe('"Ma\\"ke" <m@e.com>');
        expect(formatMailbox("Michaël", "m@e.com")).toMatch(/^=\?UTF-8\?B\?[A-Za-z0-9+/=]+\?= <m@e\.com>$/);
    });

    it("builds STARTTLS and TLS transports with the decrypted password", () => {
        const sealed = sealSecret("pw");
        const base = {
            version: 1 as const,
            host: "mail.example.com",
            username: "u",
            fromAddress: "m@example.com",
            fromName: "Mike",
            password: sealed,
            updatedBy: "a",
            updatedAt: "",
        };
        const starttls = transportOptions({ ...base, port: 587, security: "starttls" });
        expect(starttls).toMatchObject({ secure: false, requireTLS: true, auth: { user: "u", pass: "pw" } });
        const tls = transportOptions({ ...base, port: 465, security: "tls" });
        expect(tls).toMatchObject({ secure: true, requireTLS: false });
    });
});

// End to end: a client (GoTrue's role) -> the relay -> a sink server.
type Received = { from: string; to: string[]; data: string; user?: string; pass?: string };

function sink(options: { requireAuth: boolean }) {
    const received: Received[] = [];
    let auth: { user?: string; pass?: string } = {};
    const server = new SMTPServer({
        // smtp-server's built-in self-signed certificate serves STARTTLS.
        authOptional: !options.requireAuth,
        logger: false,
        onAuth(a, _session, callback) {
            auth = { user: a.username, pass: a.password };
            callback(null, { user: a.username });
        },
        onData(stream, session, callback) {
            const chunks: Buffer[] = [];
            stream.on("data", (c: Buffer) => chunks.push(c));
            stream.on("end", () => {
                received.push({
                    from: session.envelope.mailFrom ? session.envelope.mailFrom.address : "",
                    to: session.envelope.rcptTo.map((r) => r.address),
                    data: Buffer.concat(chunks).toString(),
                    ...auth,
                });
                callback();
            });
        },
    });
    return { server, received };
}

function listen(server: SMTPServer): Promise<number> {
    return new Promise((resolve) =>
        server.listen(0, "127.0.0.1", () => {
            resolve(((server as unknown as { server: { address(): AddressInfo } }).server.address()).port);
        }),
    );
}

function sendThroughRelay(port: number) {
    const client = nodemailer.createTransport({ host: "127.0.0.1", port, secure: false, ignoreTLS: true });
    return client.sendMail({
        from: "Mike <admin@mike.local>",
        to: "user@example.com",
        subject: "Confirm your signup",
        text: "Follow this link",
    });
}

function direct(overrides: Partial<MailSettingsInput>): MailSettingsInput {
    return { ...VALID, ...overrides };
}

const servers: SMTPServer[] = [];
afterAll(async () => {
    await Promise.all(servers.map((s) => new Promise<void>((r) => s.close(() => r()))));
});

describe("mail relay", () => {
    it("passes mail to the fallback unchanged when nothing is saved", async () => {
        const target = sink({ requireAuth: false });
        servers.push(target.server);
        process.env.MAIL_RELAY_FALLBACK = `127.0.0.1:${await listen(target.server)}`;
        const relay = createMailRelay();
        servers.push(relay);
        await sendThroughRelay(await listen(relay));
        expect(target.received).toHaveLength(1);
        expect(target.received[0].from).toBe("admin@mike.local");
        expect(target.received[0].to).toEqual(["user@example.com"]);
        expect(target.received[0].data).toMatch(/^From: Mike <admin@mike\.local>/m);
    });

    it("forwards over STARTTLS with credentials and the saved sender", async () => {
        process.env.NODE_TLS_REJECT_UNAUTHORIZED = "0"; // the sink's certificate is self-signed
        const target = sink({ requireAuth: true });
        servers.push(target.server);
        const port = await listen(target.server);
        // Straight to the store: validation refuses loopback hosts on purpose.
        await saveMailSettings(direct({ host: "localhost", port }), "admin@example.com");
        const relay = createMailRelay();
        servers.push(relay);
        await sendThroughRelay(await listen(relay));
        expect(target.received).toHaveLength(1);
        const got = target.received[0];
        expect(got).toMatchObject({ from: "mike@example.com", to: ["user@example.com"], user: VALID.username, pass: VALID.password });
        expect(got.data).toMatch(/^From: "Mike" <mike@example\.com>\r?$/m);
        expect(got.data).not.toMatch(/admin@mike\.local/);
        expect(got.data).toMatch(/Follow this link/);
        // The client already set one (as nodemailer does); the relay keeps it, never adds a second.
        expect(got.data.match(/^message-id:/gim)).toHaveLength(1);
    });

    it("answers 451 when the saved server cannot be reached, so GoTrue reports failure", async () => {
        await saveMailSettings(direct({ host: "localhost", port: 1 }), "admin@example.com");
        const relay = createMailRelay();
        servers.push(relay);
        await expect(sendThroughRelay(await listen(relay))).rejects.toMatchObject({ responseCode: 451 });
    });

    it("refuses connections from hosts outside MAIL_RELAY_ALLOWED_HOSTS, and everyone when unset", async () => {
        for (const allowed of ["203.0.113.9", ""]) {
            process.env.MAIL_RELAY_ALLOWED_HOSTS = allowed;
            const relay = createMailRelay();
            servers.push(relay);
            await expect(sendThroughRelay(await listen(relay))).rejects.toMatchObject({ responseCode: 554 });
        }
    });

    it("refuses an oversized message with 552 and forwards nothing", async () => {
        const target = sink({ requireAuth: false });
        servers.push(target.server);
        process.env.MAIL_RELAY_FALLBACK = `127.0.0.1:${await listen(target.server)}`;
        const relay = createMailRelay();
        servers.push(relay);
        const client = nodemailer.createTransport({ host: "127.0.0.1", port: await listen(relay), secure: false, ignoreTLS: true });
        await expect(
            client.sendMail({ from: "a@mike.local", to: "u@example.com", text: "x".repeat(3 * 1024 * 1024) }),
        ).rejects.toMatchObject({ responseCode: 552 });
        expect(target.received).toHaveLength(0);
    });
});
