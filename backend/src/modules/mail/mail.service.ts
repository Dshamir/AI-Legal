// Facade for the mail module (B5, MERCURY): outgoing mail settings
// (mail.settings.ts), the GoTrue SMTP relay (mail.relay.ts) and the admin
// routes (mail.routes.ts). Code outside the module imports from here.
export { startMailRelay } from "./mail.relay";
export { isInstanceAdmin } from "./mail.settings";
