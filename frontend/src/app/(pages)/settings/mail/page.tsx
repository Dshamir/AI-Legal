"use client";

// Settings → Mail (B5, MERCURY): where sign-up confirmations, password
// resets and invitations are sent from. Instance admins only.
import { useEffect, useState } from "react";
import { Loader2 } from "lucide-react";
import { GlassCardUI } from "@/shared/ui/GlassCardUI";
import { PillButtonUI } from "@/shared/ui/PillButtonUI";
import { SettingsHeading } from "@/app/components/settings/SettingsHeading";
import { SettingsRow } from "@/app/components/settings/SettingsRow";
import {
    SettingsDescription,
    SettingsLabel,
} from "@/app/components/settings/SettingsText";
import {
    SETTINGS_CONTROL_CLASS,
    SettingsTextInput,
} from "@/app/components/settings/SettingsTextInput";
import {
    clearMailSettings,
    getMailSettings,
    saveMailSettings,
    sendMailTest,
    type MailSecurity,
    type MailSettingsState,
} from "@/app/lib/mikeApi";
import { describeError } from "@/app/lib/userFacingError";

type Form = {
    host: string;
    port: string;
    security: MailSecurity;
    username: string;
    password: string;
    fromAddress: string;
    fromName: string;
};

const EMPTY: Form = {
    host: "",
    port: "587",
    security: "starttls",
    username: "",
    password: "",
    fromAddress: "",
    fromName: "Mike",
};

function formFrom(state: MailSettingsState | null): Form {
    const s = state?.settings;
    if (!s) return EMPTY;
    return {
        host: s.host,
        port: String(s.port),
        security: s.security,
        username: s.username,
        password: "",
        fromAddress: s.fromAddress,
        fromName: s.fromName,
    };
}

function Field({
    label,
    hint,
    children,
}: {
    label: string;
    hint?: string;
    children: React.ReactNode;
}) {
    return (
        <label className="block space-y-1">
            <span className="text-sm font-medium text-gray-900">{label}</span>
            {children}
            {hint && <span className="block text-xs text-gray-500">{hint}</span>}
        </label>
    );
}

export default function MailSettingsPage() {
    const [state, setState] = useState<MailSettingsState | null>(null);
    const [loading, setLoading] = useState(true);
    const [forbidden, setForbidden] = useState(false);
    const [form, setForm] = useState<Form>(EMPTY);
    const [busy, setBusy] = useState<"save" | "test" | "clear" | null>(null);
    const [notice, setNotice] = useState<{ ok: boolean; text: string } | null>(null);

    useEffect(() => {
        let live = true;
        getMailSettings()
            .then((result) => {
                if (!live) return;
                if (!result) setForbidden(true);
                setState(result);
                setForm(formFrom(result));
            })
            .catch((error) => {
                if (live) setNotice({ ok: false, text: describeError(error, { action: "load the mail settings" }).message });
            })
            .finally(() => live && setLoading(false));
        return () => {
            live = false;
        };
    }, []);

    const set = <K extends keyof Form>(key: K, value: Form[K]) =>
        setForm((prev) => ({ ...prev, [key]: value }));

    async function run(kind: "save" | "test" | "clear", action: () => Promise<void>, what: string) {
        setBusy(kind);
        setNotice(null);
        try {
            await action();
        } catch (error) {
            setNotice({ ok: false, text: describeError(error, { action: what }).message });
        } finally {
            setBusy(null);
        }
    }

    const save = () =>
        run("save", async () => {
            const next = await saveMailSettings({
                host: form.host.trim(),
                port: Number(form.port),
                security: form.security,
                username: form.username.trim(),
                ...(form.password ? { password: form.password } : {}),
                fromAddress: form.fromAddress.trim(),
                fromName: form.fromName.trim(),
            });
            setState(next);
            setForm(formFrom(next));
            setNotice({ ok: true, text: "Saved. New mail goes through this server from now on." });
        }, "save the mail settings");

    const test = () =>
        run("test", async () => {
            const result = await sendMailTest();
            setNotice({ ok: true, text: `Test message accepted for ${result.sentTo}. Check that inbox (and its spam folder).` });
        }, "send the test message");

    const clear = () =>
        run("clear", async () => {
            await clearMailSettings();
            const next = await getMailSettings();
            setState(next);
            setForm(formFrom(next));
            setNotice({ ok: true, text: "Removed. Mail stays on this server's built-in catcher again." });
        }, "remove the mail settings");

    if (loading) {
        return (
            <div className="flex justify-center py-12">
                <Loader2 className="h-6 w-6 animate-spin text-gray-400" />
            </div>
        );
    }

    if (forbidden) {
        return (
            <SettingsDescription>
                Only instance administrators can change where Mike sends mail from.
            </SettingsDescription>
        );
    }

    const saved = state?.settings ?? null;
    const damaged = state?.settingsError ?? null;
    const usingCatcher = !saved && !damaged;
    // Send test uses what is saved, so it waits until the edits are saved.
    const dirty = JSON.stringify(form) !== JSON.stringify(formFrom(state));

    return (
        <div className="space-y-8">
            <section className="space-y-3">
                <SettingsHeading id="mail-status">Outgoing mail</SettingsHeading>
                <GlassCardUI>
                    <SettingsRow>
                        <div className="min-w-0 space-y-1">
                            <SettingsLabel>
                                {damaged
                                    ? "Saved settings are unreadable"
                                    : !saved
                                      ? "Built-in catcher (mail does not leave this server)"
                                      : `${saved.host}:${saved.port} (${saved.security === "tls" ? "TLS" : "STARTTLS"})`}
                            </SettingsLabel>
                            <SettingsDescription>
                                {damaged
                                    ? `${damaged} Until then no mail is sent: sign-up and password-reset requests fail.`
                                    : !saved
                                    ? `Sign-up confirmations, password resets and invitations are held by ${state?.fallback ?? "the local catcher"} and never delivered. Save an SMTP server below to deliver them.`
                                      : `Sent as ${saved.fromName ? `${saved.fromName} <${saved.fromAddress}>` : saved.fromAddress}. Last changed by ${saved.updatedBy} on ${new Date(saved.updatedAt).toLocaleString()}.`}
                            </SettingsDescription>
                            {state && !state.relayEnabled && (
                                <p className="text-xs text-amber-700">
                                    The mail relay is not running on this server (MAIL_RELAY_PORT is unset), so these settings are saved but not used.
                                </p>
                            )}
                        </div>
                        {saved && (
                            <PillButtonUI
                                tone="white"
                                size="sm"
                                loading={busy === "test"}
                                disabled={busy !== null || dirty}
                                title={dirty ? "Save your changes first: the test uses the saved settings." : undefined}
                                onClick={test}
                            >
                                Send test to {state?.adminEmail}
                            </PillButtonUI>
                        )}
                    </SettingsRow>
                </GlassCardUI>
            </section>

            <section className="space-y-3">
                <SettingsHeading id="mail-server">SMTP server</SettingsHeading>
                <GlassCardUI>
                    <form
                        className="grid gap-4 p-4 sm:grid-cols-2"
                        onSubmit={(event) => {
                            event.preventDefault();
                            void save();
                        }}
                    >
                        <Field label="Host">
                            <SettingsTextInput required value={form.host} placeholder="mail.example.com" autoComplete="off" onChange={(e) => set("host", e.target.value)} />
                        </Field>
                        <div className="grid grid-cols-2 gap-3">
                            <Field label="Port">
                                <SettingsTextInput required inputMode="numeric" pattern="25|465|587|2525" title="25, 465, 587 or 2525" value={form.port} onChange={(e) => set("port", e.target.value)} />
                            </Field>
                            <Field label="Security">
                                <select
                                    className={`h-10 ${SETTINGS_CONTROL_CLASS}`}
                                    value={form.security}
                                    onChange={(e) => {
                                        const security = e.target.value as MailSecurity;
                                        set("security", security);
                                        if (form.port === "587" && security === "tls") set("port", "465");
                                        if (form.port === "465" && security === "starttls") set("port", "587");
                                    }}
                                >
                                    <option value="starttls">STARTTLS (587)</option>
                                    <option value="tls">TLS (465)</option>
                                </select>
                            </Field>
                        </div>
                        <Field label="Username">
                            <SettingsTextInput value={form.username} autoComplete="off" onChange={(e) => set("username", e.target.value)} />
                        </Field>
                        <Field
                            label="Password"
                            hint={
                                saved?.passwordSet
                                    ? "A password is saved. Leave blank to keep it; a new host or username needs it typed again. Clear the username to remove it."
                                    : "Stored encrypted. Never shown again."
                            }
                        >
                            <SettingsTextInput type="password" value={form.password} autoComplete="new-password" placeholder={saved?.passwordSet ? "••••••••" : ""} onChange={(e) => set("password", e.target.value)} />
                        </Field>
                        <Field label="Sender address" hint="Use an address this server is allowed to send for, or mail may be rejected as spam.">
                            <SettingsTextInput required type="email" value={form.fromAddress} placeholder="mike@example.com" onChange={(e) => set("fromAddress", e.target.value)} />
                        </Field>
                        <Field label="Sender name">
                            <SettingsTextInput value={form.fromName} maxLength={100} onChange={(e) => set("fromName", e.target.value)} />
                        </Field>
                        <div className="flex flex-wrap items-center gap-2 sm:col-span-2">
                            <PillButtonUI tone="black" size="sm" type="submit" loading={busy === "save"} disabled={busy !== null}>
                                Save
                            </PillButtonUI>
                            {!usingCatcher && (
                                <PillButtonUI tone="danger" size="sm" type="button" loading={busy === "clear"} disabled={busy !== null} onClick={clear}>
                                    Remove and use the catcher
                                </PillButtonUI>
                            )}
                        </div>
                    </form>
                </GlassCardUI>
                {notice && (
                    <p role="status" className={`text-sm ${notice.ok ? "text-green-700" : "text-red-700"}`}>
                        {notice.text}
                    </p>
                )}
            </section>
        </div>
    );
}
