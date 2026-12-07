// Settings → Mail (B5): the installation's outgoing SMTP server. Instance
// admins only (MIKE_ADMIN_EMAILS); everyone else gets 404, so the page and
// the API look absent rather than forbidden.
import {
    Router,
    type NextFunction,
    type Request,
    type Response,
} from "express";
import { requireAuth, requireMfaIfEnrolled } from "../../middleware/auth";
import { asyncRoute, routerErrorHandler } from "../../middleware/asyncRoute";
import { setOperation } from "../../lib/observability/sentry";
import {
    MailSettingsError,
    clearMailSettings,
    isInstanceAdmin,
    loadMailSettings,
    mailSettingsInput,
    publicMailSettings,
    saveMailSettings,
} from "./mail.settings";
import {
    fallbackTransportOptions,
    isMailRelayListening,
    sendTestMail,
} from "./mail.relay";

export const mailAdminRouter = Router();

function requireInstanceAdmin(
    _req: Request,
    res: Response,
    next: NextFunction,
): void {
    if (!isInstanceAdmin(res.locals.userEmail)) {
        res.status(404).json({ detail: "Not found" });
        return;
    }
    next();
}

mailAdminRouter.use(requireAuth, requireMfaIfEnrolled, requireInstanceAdmin);

function relayStatus() {
    const fallback = fallbackTransportOptions();
    return {
        relayEnabled: isMailRelayListening(),
        fallback: fallback ? `${fallback.host}:${fallback.port}` : null,
    };
}

// A damaged file is a state to show the admin, not a 500 that hides the
// page: while it is there, the relay answers 451 to every message.
async function currentState(res: Response) {
    let settings = null;
    let settingsError: string | null = null;
    try {
        settings = await loadMailSettings();
    } catch (err) {
        if (!(err instanceof MailSettingsError)) throw err;
        settingsError = err.message;
    }
    return {
        settings: settings ? publicMailSettings(settings) : null,
        settingsError,
        ...relayStatus(),
        adminEmail: res.locals.userEmail as string,
    };
}

function sendSettingsError(res: Response, err: unknown): boolean {
    if (err instanceof MailSettingsError) {
        res.status(400).json({ code: "mail_settings_invalid", detail: err.message });
        return true;
    }
    return false;
}

// GET /admin/mail
mailAdminRouter.get(
    "/",
    asyncRoute(async (_req, res) => {
        setOperation("settings.mail");
        res.json(await currentState(res));
    }),
);

// PUT /admin/mail
mailAdminRouter.put(
    "/",
    asyncRoute(async (req, res) => {
        setOperation("settings.mail");
        const parsed = mailSettingsInput.safeParse(req.body ?? {});
        if (!parsed.success) {
            const issue = parsed.error.issues[0];
            res.status(400).json({
                code: "mail_settings_invalid",
                detail: `${issue?.path.join(".") || "body"}: ${issue?.message ?? "invalid"}`,
            });
            return;
        }
        try {
            await saveMailSettings(parsed.data, res.locals.userEmail as string);
            res.json(await currentState(res));
        } catch (err) {
            if (!sendSettingsError(res, err)) throw err;
        }
    }),
);

// DELETE /admin/mail — back to the local catcher.
mailAdminRouter.delete(
    "/",
    asyncRoute(async (_req, res) => {
        setOperation("settings.mail");
        await clearMailSettings();
        res.status(204).end();
    }),
);

// POST /admin/mail/test — one message to the admin's own address, never another.
mailAdminRouter.post(
    "/test",
    asyncRoute(async (_req, res) => {
        setOperation("settings.mail");
        let settings;
        try {
            settings = await loadMailSettings();
        } catch (err) {
            if (sendSettingsError(res, err)) return;
            throw err;
        }
        if (!settings) {
            res.status(409).json({
                code: "mail_not_configured",
                detail: "Save an SMTP server first.",
            });
            return;
        }
        try {
            const result = await sendTestMail(
                settings,
                res.locals.userEmail as string,
                process.env.FRONTEND_URL?.trim() ?? "",
            );
            res.json({ sentTo: res.locals.userEmail, ...result });
        } catch (err) {
            if (sendSettingsError(res, err)) return;
            // The server's own answer (bad login, TLS, refused) is what an
            // admin needs to fix the settings; nodemailer never includes the
            // password in it. 422, not 5xx: the frontend shows 4xx details
            // and replaces 5xx ones with a generic line (roaster r8).
            res.status(422).json({
                code: "mail_send_failed",
                detail: `The mail server did not accept the message: ${(err as Error).message.slice(0, 300)}`,
            });
        }
    }),
);

mailAdminRouter.use(routerErrorHandler("[admin-mail]"));
