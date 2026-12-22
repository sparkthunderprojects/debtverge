import { createContext, useContext } from "react";
import type { CallDetail, PendingCall, Presence, UnmatchedCall } from "@/core/call-hooks";

/* The phone, as every app sees it. Storm Call provides it; the other apps only read it (to show a call button, the call state, and so on).
   When Storm Call is not licensed or not loaded, the hook returns null. */
export type Phase = "off" | "connecting" | "ready" | "unavailable" | "error";
export interface Live {
  callId: string; direction: "inbound" | "outbound"; phone: string; name: string | null; caseId: string | null;
  stage: "ringing" | "connected" | "ended"; muted: boolean; onHold: boolean; recording: "recording" | "paused" | "none"; connectedAt: number | null; endedAt: number | null; notice: string | null;
}
export interface Incoming { callId: string; phone: string; name: string | null }

export interface Ctx {
  enabled: boolean; phase: Phase; message: string | null; presence: string; open: boolean; setOpen: (o: boolean) => void;
  live: Live | null; incoming: Incoming | null; detail: CallDetail | null; busy: boolean; error: string | null;
  pending: PendingCall[]; unmatched: UnmatchedCall[]; team: Presence[];
  dial: (caseId: string, phone: string) => Promise<void>; answer: () => void; decline: () => void; hangup: () => void;
  toggleMute: () => void; toggleHold: () => Promise<void>; pauseRecording: (reason: string) => Promise<void>; resumeRecording: () => Promise<void>;
  transfer: (kind: string, target: { user?: string; phone?: string }) => Promise<void>;
  addParticipant: (p: { name: string; role: string; type: string; user?: string; phone?: string }) => Promise<void>; removeParticipant: (id: string) => Promise<void>;
  note: (text: string, tag: string, followUp: boolean, due: string | null) => Promise<void>;
  sendDigits: (d: string) => void; setStatus: (s: string) => Promise<void>; refresh: () => Promise<void>; clearLive: () => void; reloadDetail: () => Promise<void>;
}
export const SoftphoneContext = createContext<Ctx | null>(null);
export const useSoftphone = () => { const c = useContext(SoftphoneContext); if (!c) throw new Error("Softphone is not mounted"); return c; };
export const useSoftphoneOptional = () => useContext(SoftphoneContext);

/** Any app can ask to open a client's case; the app that owns cases listens. This keeps the phone from knowing about other apps. */
export const OPEN_CASE_EVENT = "stormcall:open-case";
export const requestOpenCase = (caseId: string) => window.dispatchEvent(new CustomEvent(OPEN_CASE_EVENT, { detail: caseId }));
