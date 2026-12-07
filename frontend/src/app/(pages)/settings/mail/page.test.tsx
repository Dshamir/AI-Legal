import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import {
    getMailSettings,
    sendMailTest,
    type MailSettingsState,
} from "@/app/lib/mikeApi";
import MailSettingsPage from "./page";

vi.mock("@/app/lib/mikeApi", () => ({
    getMailSettings: vi.fn(),
    saveMailSettings: vi.fn(),
    clearMailSettings: vi.fn(),
    sendMailTest: vi.fn(),
}));

const BASE: MailSettingsState = {
    settings: null,
    settingsError: null,
    relayEnabled: true,
    fallback: "mailpit:1025",
    adminEmail: "admin@example.com",
};

const SAVED: MailSettingsState = {
    ...BASE,
    settings: {
        host: "mail.example.com",
        port: 587,
        security: "starttls",
        username: "mike@example.com",
        fromAddress: "mike@example.com",
        fromName: "Mike",
        passwordSet: true,
        updatedBy: "admin@example.com",
        updatedAt: "2026-12-07T02:00:00.000Z",
    },
};

describe("Settings → Mail (B5)", () => {
    beforeEach(() => vi.clearAllMocks());

    it("tells a non-admin the page is not theirs", async () => {
        vi.mocked(getMailSettings).mockResolvedValue(null);
        render(<MailSettingsPage />);
        expect(await screen.findByText(/Only instance administrators/)).toBeInTheDocument();
    });

    it("shows the catcher when nothing is saved, with no test button", async () => {
        vi.mocked(getMailSettings).mockResolvedValue(BASE);
        render(<MailSettingsPage />);
        expect(await screen.findByText(/Built-in catcher/)).toBeInTheDocument();
        expect(screen.queryByRole("button", { name: /Send test/ })).not.toBeInTheDocument();
    });

    it("shows the saved server and sends a test only while there are no unsaved edits", async () => {
        vi.mocked(getMailSettings).mockResolvedValue(SAVED);
        vi.mocked(sendMailTest).mockResolvedValue({ sentTo: "admin@example.com", accepted: 1, response: "250 OK" });
        render(<MailSettingsPage />);
        expect(await screen.findByText("mail.example.com:587 (STARTTLS)")).toBeInTheDocument();
        const testButton = screen.getByRole("button", { name: "Send test to admin@example.com" });
        expect(testButton).toBeEnabled();
        await userEvent.click(testButton);
        expect(await screen.findByRole("status")).toHaveTextContent("Test message accepted for admin@example.com");

        await userEvent.type(screen.getByDisplayValue("mail.example.com"), "x");
        expect(testButton).toBeDisabled();
    });

    it("says so when the saved settings are damaged, and offers removal", async () => {
        vi.mocked(getMailSettings).mockResolvedValue({ ...BASE, settingsError: "The saved mail settings are unreadable." });
        render(<MailSettingsPage />);
        expect(await screen.findByText("Saved settings are unreadable")).toBeInTheDocument();
        expect(screen.getByRole("button", { name: /Remove and use the catcher/ })).toBeInTheDocument();
    });
});
