// SMTP relay between GoTrue and the outside world (B5, MERCURY layer).
//
// GoTrue reads its SMTP server from the environment once, at start. To make
// the server a setting an admin can change at runtime, GoTrue sends to this
// relay instead (GOTRUE_SMTP_HOST=backend, GOTRUE_SMTP_PORT=MAIL_RELAY_PORT),
// and the relay forwards each message with whatever Settings → Mail holds at
// that moment. GoTrue keeps building its own messages and links, unchanged.
//
//   saved settings  -> the admin's server (STARTTLS or TLS, with credentials);
//                      From is rewritten to the saved sender
//   no settings     -> MAIL_RELAY_FALLBACK (host:port, Mailpit), unchanged
//
// The relay listens only inside the Compose network (the port is never
// published), offers neither AUTH nor STARTTLS (GoTrue sends no credentials,
// as with Mailpit), and accepts connections only from MAIL_RELAY_ALLOWED_HOSTS
// (the auth container). A forwarding failure is answered with 451, so GoTrue
// reports the failure instead of the user waiting for mail that never left.
import crypto from "node:crypto";
import dns from "node:dns/promises";
import { isIP } from "node:net";
import nodemailer from "nodemailer";
import type SMTPTransport from "nodemailer/lib/smtp-transport";
import { SMTPServer, type SMTPServerSession } from "smtp-server";
import {
    loadMailSettings,
    openSecret,
    type StoredMailSettings,
} from "./mail.settings";

const MAX_MESSAGE_BYTES = 2 * 1024 * 1024;
const MAX_RECIPIENTS = 10;

export function transportOptions(
    settings: StoredMailSettings,
): SMTPTransport.Options {
    return {
        host: settings.host,
        port: settings.port,
        secure: settings.security === "tls",
        requireTLS: settings.security === "starttls",
        auth: settings.username
            ? {
                  user: settings.username,
                  pass: settings.password ? openSecret(settings.password) : "",
              }
            : undefined,
        connectionTimeout: 15_000,
        greetingTimeout: 15_000,
        socketTimeout: 30_000,
        tls: { servername: settings.host, minVersion: "TLSv1.2" },
    };
}

export function fallbackTransportOptions(): SMTPTransport.Options | null {
    const raw = process.env.MAIL_RELAY_FALLBACK?.trim();
    if (!raw) return null;
    const match = /^([^:\s]+):(\d{1,5})$/.exec(raw);
    if (!match) return null;
    // Mailpit: plaintext, no credentials, inside the Compose network.
    return {
        host: match[1],
        port: Number(match[2]),
        secure: false,
        ignoreTLS: true,
        connectionTimeout: 10_000,
        socketTimeout: 30_000,
    };
}

/** RFC 5322 mailbox; RFC 2047 encodes a display name that is not plain ASCII. */
export function formatMailbox(name: string, address: string): string {
    if (!name) return `<${address}>`;
    const display = /^[\x20-\x7e]*$/.test(name)
        ? `"${name.replace(/(["\\])/g, "\\$1")}"`
        : `=?UTF-8?B?${Buffer.from(name, "utf8").toString("base64")}?=`;
    return `${display} <${address}>`;
}

/**
 * Replace the From (and any Sender) header of a raw RFC 5322 message,
 * including folded continuation lines; the body is untouched. GoTrue's
 * messages carry no Message-ID, which large providers reject, so one is
 * added (on the sender's domain) when absent.
 */
export function rewriteFrom(raw: Buffer, mailbox: string): Buffer {
    const text = raw.toString("latin1");
    const crlf = text.indexOf("\r\n\r\n");
    const lf = text.indexOf("\n\n");
    const end = crlf !== -1 && (lf === -1 || crlf < lf) ? crlf : lf;
    const eol = end === crlf && crlf !== -1 ? "\r\n" : "\n";
    const head = end === -1 ? text : text.slice(0, end);
    const rest = end === -1 ? "" : text.slice(end);
    const kept: string[] = [];
    let dropping = false;
    for (const line of head.split(eol)) {
        if (/^[ \t]/.test(line)) {
            if (!dropping) kept.push(line);
            continue;
        }
        dropping = /^(from|sender)\s*:/i.test(line);
        if (!dropping) kept.push(line);
    }
    const extra: string[] = [];
    if (!kept.some((line) => /^message-id\s*:/i.test(line))) {
        const domain = /@([^>\s]+)>?\s*$/.exec(mailbox)?.[1] ?? "mike.invalid";
        extra.push(`Message-ID: <${crypto.randomUUID()}@${domain}>`);
    }
    return Buffer.from(
        [`From: ${mailbox}`, ...extra, ...kept].join(eol) + rest,
        "latin1",
    );
}

function normalizeAddress(address: string): string {
    return address.startsWith("::ffff:") ? address.slice(7) : address;
}

// Unset or empty allows nobody: the relay never runs open (roaster r8).
async function allowedPeers(): Promise<Set<string>> {
    const hosts = (process.env.MAIL_RELAY_ALLOWED_HOSTS ?? "")
        .split(",")
        .map((value) => value.trim())
        .filter(Boolean);
    const allowed = new Set<string>();
    for (const host of hosts) {
        if (isIP(host)) {
            allowed.add(host);
            continue;
        }
        try {
            for (const { address } of await dns.lookup(host, { all: true })) {
                allowed.add(normalizeAddress(address));
            }
        } catch {
            // A stopped container does not resolve; it cannot connect either.
        }
    }
    return allowed;
}

function smtpError(message: string, responseCode: number): Error {
    return Object.assign(new Error(message), { responseCode });
}

/** Forward one message as the settings in force right now say. */
export async function forwardMessage(
    raw: Buffer,
    envelope: { from: string; to: string[] },
): Promise<{ via: "settings" | "fallback"; host: string }> {
    const settings = await loadMailSettings();
    if (settings) {
        const transport = nodemailer.createTransport(transportOptions(settings));
        try {
            await transport.sendMail({
                envelope: { from: settings.fromAddress, to: envelope.to },
                raw: rewriteFrom(
                    raw,
                    formatMailbox(settings.fromName, settings.fromAddress),
                ),
            });
        } finally {
            transport.close();
        }
        return { via: "settings", host: settings.host };
    }
    const fallback = fallbackTransportOptions();
    if (!fallback) {
        throw new Error("no mail settings saved and no MAIL_RELAY_FALLBACK");
    }
    const transport = nodemailer.createTransport(fallback);
    try {
        await transport.sendMail({ envelope, raw });
    } finally {
        transport.close();
    }
    return { via: "fallback", host: String(fallback.host) };
}

function envelopeOf(session: SMTPServerSession): { from: string; to: string[] } {
    const from = session.envelope.mailFrom;
    return {
        from: from ? from.address : "",
        to: session.envelope.rcptTo.map((rcpt) => rcpt.address),
    };
}

export function createMailRelay(): SMTPServer {
    const server = new SMTPServer({
        name: "mike-mail-relay",
        banner: "Mike mail relay",
        disabledCommands: ["AUTH", "STARTTLS"],
        authOptional: true,
        size: MAX_MESSAGE_BYTES,
        logger: false,
        // A forward in flight must not hold shutdown past the process deadline.
        closeTimeout: 5_000,
        onConnect(session, callback) {
            allowedPeers()
                .then((allowed) => {
                    const peer = normalizeAddress(session.remoteAddress);
                    if (!allowed.has(peer)) {
                        console.warn(`[mail-relay] refused connection from ${peer}`);
                        return callback(smtpError("Relay not permitted", 554));
                    }
                    callback();
                })
                .catch(() => callback(smtpError("Relay unavailable", 421)));
        },
        onRcptTo(_address, session, callback) {
            if (session.envelope.rcptTo.length >= MAX_RECIPIENTS) {
                return callback(smtpError("Too many recipients", 452));
            }
            callback();
        },
        onData(stream, session, callback) {
            // `size` only flags an oversized message; stop buffering it (roaster r8).
            const chunks: Buffer[] = [];
            let bytes = 0;
            stream.on("data", (chunk: Buffer) => {
                bytes += chunk.length;
                if (bytes <= MAX_MESSAGE_BYTES) chunks.push(chunk);
            });
            stream.on("error", (err) => callback(err));
            stream.on("end", () => {
                if (
                    bytes > MAX_MESSAGE_BYTES ||
                    (stream as { sizeExceeded?: boolean }).sizeExceeded
                ) {
                    return callback(smtpError("Message too large", 552));
                }
                const envelope = envelopeOf(session);
                forwardMessage(Buffer.concat(chunks), envelope)
                    .then(({ via, host }) => {
                        console.log(
                            `[mail-relay] sent via ${via} (${host}) to ${envelope.to.length} recipient(s)`,
                        );
                        callback();
                    })
                    .catch((err: Error) => {
                        console.error(
                            `[mail-relay] forwarding failed: ${err.message.slice(0, 300)}`,
                        );
                        callback(smtpError("Mail could not be forwarded; try again later", 451));
                    });
            });
        },
    });
    server.on("error", (err) => {
        console.error(`[mail-relay] ${err.message}`);
    });
    return server;
}

let relayListening = false;

/** True only while the relay actually holds its port (Settings → Mail shows it). */
export function isMailRelayListening(): boolean {
    return relayListening;
}

/** Starts the relay when MAIL_RELAY_PORT is set; returns null otherwise. */
export function startMailRelay(): SMTPServer | null {
    const port = Number(process.env.MAIL_RELAY_PORT);
    if (!Number.isInteger(port) || port <= 0) return null;
    const server = createMailRelay();
    server.on("error", () => {
        relayListening = false;
    });
    server.on("close", () => {
        relayListening = false;
    });
    server.listen(port, () => {
        relayListening = true;
        console.log(`Mail relay listening on port ${port}`);
    });
    return server;
}

/** The test message an admin sends to their own address from Settings → Mail. */
export async function sendTestMail(
    settings: StoredMailSettings,
    to: string,
    site: string,
): Promise<{ accepted: number; response: string }> {
    const transport = nodemailer.createTransport(transportOptions(settings));
    try {
        const info = await transport.sendMail({
            from: formatMailbox(settings.fromName, settings.fromAddress),
            to,
            subject: "Mike: test message",
            text:
                `This is a test message from Mike${site ? ` at ${site}` : ""}.\n\n` +
                `It was sent through ${settings.host}:${settings.port} ` +
                `(${settings.security === "tls" ? "TLS" : "STARTTLS"}). ` +
                "Sign-up confirmations and password resets use the same server.\n",
        });
        return {
            accepted: info.accepted.length,
            response: String(info.response ?? "").slice(0, 200),
        };
    } finally {
        transport.close();
    }
}
