import { createClient } from "npm:@supabase/supabase-js@2";

// Sends the emails DeskVerge has queued (agent replies and the automatic acknowledgement).
// Not for browsers: it only answers to the database, which proves itself with a secret held in the vault.
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const APP = "https://app.debtverge.com";
const DOMAIN = "desk.debtverge.com";

type Job = {
  id: string; body: string; author_name: string; ticket_number: number; subject: string; token: string; cc: string[];
  to_email: string; to_name: string; brand: string; color?: string | null; inbox: string; signature: string | null; in_reply_to: string | null;
};

function html(j: Job): string {
  const paras = esc(j.body).split(/\n{2,}/).map((p) => `<p style="margin:0 0 14px;line-height:1.6">${p.replace(/\n/g, "<br>")}</p>`).join("");
  const sig = j.signature ? `<p style="margin:18px 0 0;color:#475569;line-height:1.5">${esc(j.signature).replace(/\n/g, "<br>")}</p>` : "";
  const link = `${APP}/ticket/${j.token}`;
  const col = /^#[0-9a-fA-F]{6}$/.test(j.color ?? "") ? j.color : "#0f766e";
  return `<!doctype html><html><body style="margin:0;background:#f1f5f9;padding:24px 12px;font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#0f172a">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<table role="presentation" width="560" cellpadding="0" cellspacing="0" style="max-width:560px;width:100%;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e2e8f0">
<tr><td style="padding:18px 28px;background:${col};color:#ffffff;font-size:16px;font-weight:600">${esc(j.brand)}</td></tr>
<tr><td style="padding:28px 28px 8px;font-size:15px">${paras}${sig}</td></tr>
<tr><td style="padding:8px 28px 28px"><a href="${link}" style="display:inline-block;background:${col};color:#ffffff;text-decoration:none;padding:11px 20px;border-radius:9px;font-size:14px;font-weight:600">View your request</a>
<p style="margin:16px 0 0;font-size:12px;color:#64748b">Request #${j.ticket_number}. You can reply to this email and your answer will be added to the conversation.</p></td></tr>
</table></td></tr></table></body></html>`;
}

async function sendOne(j: Job, key: string): Promise<{ ok: boolean; id?: string; error?: string }> {
  const text = `${j.body}${j.signature ? `\n\n${j.signature}` : ""}\n\nView your request: ${APP}/ticket/${j.token}\nRequest #${j.ticket_number}. Reply to this email to add to the conversation.`;
  const headers: Record<string, string> = {};
  if (j.in_reply_to) { headers["In-Reply-To"] = j.in_reply_to; headers["References"] = j.in_reply_to; }
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json", "Idempotency-Key": `desk-msg-${j.id}` },
    body: JSON.stringify({
      from: `${j.brand.replace(/[<>",]/g, "")} <${j.inbox}@${DOMAIN}>`,
      to: [j.to_name ? `${j.to_name.replace(/[<>",]/g, "")} <${j.to_email}>` : j.to_email],
      cc: j.cc?.length ? j.cc : undefined,
      reply_to: `${j.inbox}+${j.token}@${DOMAIN}`,
      subject: `Re: ${j.subject} [#${j.ticket_number}]`,
      html: html(j), text, headers,
    }),
  });
  const out = await res.json().catch(() => ({}));
  if (res.ok && out.id) return { ok: true, id: out.id };
  return { ok: false, error: `${res.status} ${out.message ?? out.name ?? "send failed"}` };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: ok } = await db.rpc("desk_mail_secret_ok", { p_secret: req.headers.get("x-desk-secret") ?? "" });
  if (ok !== true) return json({ error: "Not allowed" }, 403);
  const key = Deno.env.get("RESEND_API_KEY");
  if (!key) return json({ error: "Email is not configured" }, 503);

  const { data: jobs, error } = await db.rpc("desk_mail_pull", { p_limit: 20 });
  if (error) return json({ error: error.message }, 500);
  let sent = 0, failed = 0;
  for (const j of (jobs ?? []) as Job[]) {
    const r = await sendOne(j, key);
    await db.rpc("desk_mail_done", { p_id: j.id, p_ok: r.ok, p_email_id: r.id ?? null, p_error: r.error ?? null });
    r.ok ? sent++ : failed++;
  }
  return json({ sent, failed });
});
