import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { CheckCircle2, Loader2, Plus, X } from "lucide-react";
import { portalSfsGet, portalSfsSave, portalSfsSubmit, SessionEnded, type PortalSfs, type SfsFrequency, type SfsLine } from "@/apps/debtverge/lib/client-portal-api";

const gbp = (n = 0) => new Intl.NumberFormat("en-GB", { style: "currency", currency: "GBP" }).format(n);
const dayShort = (d?: string | null) => (d ? new Date(d).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "");
const FACTOR: Record<SfsFrequency, number> = { weekly: 52 / 12, fortnightly: 26 / 12, four_weekly: 13 / 12, monthly: 1, quarterly: 1 / 3, annual: 1 / 12 };
const FREQS: [SfsFrequency, string][] = [["weekly", "every week"], ["fortnightly", "every 2 weeks"], ["four_weekly", "every 4 weeks"], ["monthly", "every month"], ["quarterly", "every 3 months"], ["annual", "every year"]];
const EMPLOYMENT: [string, string][] = [["employed", "Employed"], ["self_employed", "Self-employed"], ["unemployed", "Not working"], ["retired", "Retired"], ["sick_or_disabled", "Unable to work"], ["carer", "Caring for someone"], ["student", "Student"], ["other", "Something else"]];

type Group = "income" | "essential" | "discretionary" | "priority";
interface Section { key: string; group: Group; title: string; help: string; suggestions: string[] }
const SECTIONS: Section[] = [
  { key: "inc_work", group: "income", title: "Money from work", help: "Take-home pay, after tax.", suggestions: ["Wages", "Self-employed profit", "Second job"] },
  { key: "inc_benefits", group: "income", title: "Benefits and credits", help: "Whatever you receive, even if it is paid to someone else in the house.", suggestions: ["Universal Credit", "Child benefit", "Housing benefit", "Personal Independence Payment", "Tax credits"] },
  { key: "inc_pensions", group: "income", title: "Pensions", help: "State pension and any other pension.", suggestions: ["State pension", "Private or work pension"] },
  { key: "inc_other", group: "income", title: "Other money coming in", help: "Maintenance, lodger rent, help from family.", suggestions: ["Maintenance", "Rent from a lodger", "Help from family"] },
  { key: "housing", group: "essential", title: "Your home", help: "Where you live.", suggestions: ["Rent", "Mortgage", "Council tax", "Buildings and contents insurance", "Service charge or ground rent"] },
  { key: "utilities", group: "essential", title: "Gas, electricity and water", help: "", suggestions: ["Gas", "Electricity", "Water"] },
  { key: "communications", group: "essential", title: "Phone, internet and TV", help: "", suggestions: ["Mobile phone", "Broadband", "TV licence"] },
  { key: "insurance", group: "essential", title: "Insurance", help: "Not including home insurance, which goes under your home.", suggestions: ["Life insurance", "Health insurance", "Pet insurance"] },
  { key: "transport", group: "essential", title: "Getting around", help: "What you need for work and daily life.", suggestions: ["Fuel", "Car insurance", "Road tax", "MOT and servicing", "Bus or train fares"] },
  { key: "food", group: "essential", title: "Food and household", help: "", suggestions: ["Food shopping", "Cleaning and toiletries"] },
  { key: "personal", group: "essential", title: "Personal costs", help: "", suggestions: ["Clothing", "Haircuts", "Prescriptions and medical costs"] },
  { key: "children", group: "essential", title: "Children and family", help: "", suggestions: ["Childcare", "School costs", "Maintenance you pay", "Children's clothing"] },
  { key: "ess_other", group: "essential", title: "Any other must-pay costs", help: "", suggestions: [] },
  { key: "leisure", group: "discretionary", title: "Leisure and extras", help: "Be honest here: it helps us find what is realistic.", suggestions: ["Eating out and takeaways", "Subscriptions", "Hobbies", "Holidays", "Gifts"] },
  { key: "dis_other", group: "discretionary", title: "Anything else you spend on", help: "", suggestions: [] },
  { key: "priority", group: "priority", title: "Bills you are behind on", help: "Rent, mortgage, council tax, gas, electricity, fines or child maintenance where you pay something towards what you owe. Do not list the debts on your plan here.", suggestions: ["Rent arrears", "Council tax arrears", "Gas or electricity arrears", "Court fine"] },
];
const GROUP_TITLE: Record<Group, string> = { income: "Money coming in", essential: "Money going out: the essentials", discretionary: "Money going out: the extras", priority: "Bills you are catching up on" };
const CAT_TO_SECTION: Record<string, string> = { income: "inc_other", essential_expense: "ess_other", discretionary_expense: "dis_other", debt_repayment: "priority" };

const blank = (section: string): SfsLine => ({ section, item: "", amount: "", frequency: "monthly" });
const monthly = (l: SfsLine) => Math.round((Number(l.amount) || 0) * FACTOR[l.frequency] * 100) / 100;
const Card = ({ children }: { children: React.ReactNode }) => <section className="rounded-2xl bg-white p-5 shadow-sm ring-1 ring-slate-200">{children}</section>;
const field = "rounded-lg border border-slate-300 bg-white px-3 py-2.5 outline-none focus:border-teal-700 focus:ring-2 focus:ring-teal-700/20";

/** The client's budget form: fills in, saves as they go, goes to the adviser to check. */
export function ClientBudget({ session, reload }: { session: string; reload: () => void }) {
  const [sfs, setSfs] = useState<PortalSfs | null>(null);
  const [lines, setLines] = useState<SfsLine[]>([]);
  const [adults, setAdults] = useState(1); const [children, setChildren] = useState(0); const [emp, setEmp] = useState(""); const [note, setNote] = useState("");
  const [declared, setDeclared] = useState(false);
  const [saved, setSaved] = useState<"idle" | "saving" | "saved" | "error">("idle"); const [err, setErr] = useState<string | null>(null); const [busy, setBusy] = useState(false); const [editing, setEditing] = useState(false);
  const reloadRef = useRef(reload); reloadRef.current = reload;
  const dirty = useRef(false); const timer = useRef<number | undefined>(undefined);

  const load = useCallback(async () => {
    try {
      const s = await portalSfsGet(session); setSfs(s);
      let ls = s.lines.map((l) => ({ ...l, amount: String(l.amount) }));
      if (s.state === "none" && s.current.length) ls = s.current.map((c) => ({ section: CAT_TO_SECTION[c.category] ?? "ess_other", item: c.label, amount: String(c.amount), frequency: "monthly" as SfsFrequency }));
      setLines(ls); setAdults(s.adults ?? 1); setChildren(s.children ?? 0); setEmp(s.employment ?? ""); setNote(s.note ?? ""); dirty.current = false;
    } catch (e) { if (e instanceof SessionEnded) reloadRef.current(); else setErr(e instanceof Error ? e.message : "Could not load the form"); }
  }, [session]);
  useEffect(() => { void load(); }, [load]);

  const open = sfs && (sfs.state === "draft" || sfs.state === "none" || editing);
  const save = useCallback(async () => {
    setSaved("saving");
    try { await portalSfsSave(session, { adults, children, employment: emp || null }, note, lines); setSaved("saved"); dirty.current = false; }
    catch (e) { if (e instanceof SessionEnded) { reloadRef.current(); return; } setSaved("error"); setErr(e instanceof Error ? e.message : "Could not save"); }
  }, [session, adults, children, emp, note, lines]);
  useEffect(() => {
    if (!open || !dirty.current) return;
    window.clearTimeout(timer.current); timer.current = window.setTimeout(() => void save(), 1500);
    return () => window.clearTimeout(timer.current);
  }, [lines, adults, children, emp, note, open, save]);
  const touch = <T,>(set: (v: T) => void) => (v: T) => { dirty.current = true; setSaved("idle"); setErr(null); set(v); };

  const totals = useMemo(() => {
    const g: Record<Group, number> = { income: 0, essential: 0, discretionary: 0, priority: 0 };
    for (const l of lines) { const s = SECTIONS.find((x) => x.key === l.section); if (s) g[s.group] += monthly(l); }
    return { ...g, left: g.income - g.essential - g.discretionary - g.priority };
  }, [lines]);

  const update = (i: number, patch: Partial<SfsLine>) => touch(setLines)(lines.map((l, j) => (j === i ? { ...l, ...patch } : l)));
  const add = (section: string, item = "") => touch(setLines)([...lines, { ...blank(section), item }]);
  const remove = (i: number) => touch(setLines)(lines.filter((_, j) => j !== i));

  const send = async () => {
    setBusy(true); setErr(null);
    try { window.clearTimeout(timer.current); await portalSfsSave(session, { adults, children, employment: emp || null }, note, lines); await portalSfsSubmit(session); setEditing(false); setDeclared(false); await load(); reload(); }
    catch (e) { if (e instanceof SessionEnded) { reload(); return; } setErr(e instanceof Error ? e.message : "Could not send the form"); }
    setBusy(false);
  };

  if (!sfs) return <Card><p className="flex items-center gap-2 text-sm text-slate-600"><Loader2 className="h-4 w-4 animate-spin" /> Loading your budget…</p>{err && <p role="alert" className="mt-3 text-sm text-rose-800">{err}</p>}</Card>;

  if (sfs.state === "submitted" && !editing) return (
    <Card>
      <h2 className="text-lg font-semibold">Your budget form is with your adviser</h2>
      <p className="mt-2 text-sm text-slate-700">You sent it on {dayShort(sfs.submitted_at)}. Your adviser will check it against your documents and may call you. You do not need to do anything else.</p>
      <p className="mt-3 text-sm text-slate-600">If you sent it by mistake or something has changed, send your adviser a message from the Messages tab and they can send it back to you.</p>
    </Card>
  );

  return (
    <>
      <Card>
        <h2 className="text-lg font-semibold">Your income and spending</h2>
        {sfs.state === "accepted" && !editing ? (
          <>
            <p className="mt-2 flex items-center gap-2 text-sm text-emerald-800"><CheckCircle2 className="h-4 w-4" /> Checked and accepted by your adviser on {dayShort(sfs.accepted_at)}.</p>
            <p className="mt-2 text-sm text-slate-600">If your money has changed, you can update it and send it to us again.</p>
            <button onClick={() => { setEditing(true); dirty.current = false; }} className="mt-3 rounded-lg bg-teal-800 px-5 py-3 font-medium text-white hover:bg-teal-900">Update my budget</button>
          </>
        ) : (
          <>
            <p className="mt-2 text-sm text-slate-700">Fill in what you can. Your answers save as you go, so you can leave and come back. Give the amount and how often you get or pay it, and we work out the monthly figure.</p>
            {sfs.return_note && <p role="status" className="mt-3 rounded-lg bg-amber-50 p-3 text-sm text-amber-900"><span className="font-medium">Your adviser asked: </span>{sfs.return_note}</p>}
            {sfs.state === "none" && sfs.current.length > 0 && <p className="mt-3 rounded-lg bg-sky-50 p-3 text-sm text-sky-900">We have filled in the figures we hold already. Please correct anything that is out of date.</p>}
          </>
        )}
      </Card>

      {(sfs.state !== "accepted" || editing) && (
        <>
          <Card>
            <h3 className="font-semibold">Your household</h3>
            <div className="mt-3 grid grid-cols-2 gap-3 sm:grid-cols-3">
              <label className="text-sm">Adults<input type="number" min={1} max={10} value={adults} onChange={(e) => touch(setAdults)(Number(e.target.value) || 1)} className={`${field} mt-1 w-full`} /></label>
              <label className="text-sm">Children<input type="number" min={0} max={15} value={children} onChange={(e) => touch(setChildren)(Number(e.target.value) || 0)} className={`${field} mt-1 w-full`} /></label>
              <label className="col-span-2 text-sm sm:col-span-1">Your work situation
                <select value={emp} onChange={(e) => touch(setEmp)(e.target.value)} className={`${field} mt-1 w-full`}><option value="">Choose…</option>{EMPLOYMENT.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
            </div>
          </Card>

          {(["income", "essential", "discretionary", "priority"] as Group[]).map((g) => (
            <div key={g} className="space-y-4">
              <h3 className="px-1 pt-2 text-base font-semibold text-slate-900">{GROUP_TITLE[g]}</h3>
              {SECTIONS.filter((s) => s.group === g).map((s) => {
                const rows = lines.map((l, i) => [l, i] as const).filter(([l]) => l.section === s.key);
                const unused = s.suggestions.filter((x) => !rows.some(([l]) => l.item === x));
                return (
                  <Card key={s.key}>
                    <h4 className="font-medium">{s.title}</h4>
                    {s.help && <p className="mt-0.5 text-sm text-slate-600">{s.help}</p>}
                    <ul className="mt-3 space-y-3">
                      {rows.map(([l, i]) => (
                        <li key={i} className="rounded-xl bg-slate-50 p-3">
                          <div className="flex items-center gap-2">
                            <label className="sr-only" htmlFor={`i${i}`}>What is it</label>
                            <input id={`i${i}`} value={l.item} maxLength={80} onChange={(e) => update(i, { item: e.target.value })} placeholder="What is it?" className={`${field} min-w-0 flex-1`} />
                            <button onClick={() => remove(i)} aria-label={`Remove ${l.item || "this line"}`} className="rounded-lg p-2 text-slate-500 hover:bg-slate-200"><X className="h-4 w-4" /></button>
                          </div>
                          <div className="mt-2 flex flex-wrap items-center gap-2">
                            <span className="text-slate-500">£</span>
                            <label className="sr-only" htmlFor={`a${i}`}>Amount in pounds</label>
                            <input id={`a${i}`} inputMode="decimal" type="number" min={0} step="0.01" value={l.amount} onChange={(e) => update(i, { amount: e.target.value })} className={`${field} w-28 tabular-nums`} />
                            <label className="sr-only" htmlFor={`f${i}`}>How often</label>
                            <select id={`f${i}`} value={l.frequency} onChange={(e) => update(i, { frequency: e.target.value as SfsFrequency })} className={field}>{FREQS.map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
                            {l.frequency !== "monthly" && Number(l.amount) > 0 && <span className="text-sm text-slate-600 tabular-nums">about {gbp(monthly(l))} a month</span>}
                          </div>
                        </li>
                      ))}
                    </ul>
                    <div className="mt-3 flex flex-wrap gap-2">
                      {unused.slice(0, 6).map((x) => <button key={x} onClick={() => add(s.key, x)} className="rounded-full border border-slate-300 px-3 py-1.5 text-sm hover:border-teal-700 hover:text-teal-900"><Plus className="mr-1 inline h-3.5 w-3.5" />{x}</button>)}
                      <button onClick={() => add(s.key)} className="rounded-full border border-dashed border-slate-400 px-3 py-1.5 text-sm text-slate-700 hover:border-teal-700"><Plus className="mr-1 inline h-3.5 w-3.5" />Something else</button>
                    </div>
                  </Card>
                );
              })}
            </div>
          ))}

          <Card>
            <h3 className="font-semibold">Anything we should know?</h3>
            <label htmlFor="bnote" className="sr-only">Notes for your adviser</label>
            <textarea id="bnote" value={note} maxLength={1500} rows={3} onChange={(e) => touch(setNote)(e.target.value)} placeholder="For example: my hours are changing next month" className={`${field} mt-2 w-full`} />
          </Card>

          <Card>
            <h3 className="font-semibold">Your monthly total</h3>
            <dl className="mt-3 space-y-1.5 text-sm tabular-nums">
              <div className="flex justify-between"><dt>Coming in</dt><dd>{gbp(totals.income)}</dd></div>
              <div className="flex justify-between"><dt>Essentials</dt><dd>{gbp(totals.essential)}</dd></div>
              <div className="flex justify-between"><dt>Extras</dt><dd>{gbp(totals.discretionary)}</dd></div>
              <div className="flex justify-between"><dt>Catching up on bills</dt><dd>{gbp(totals.priority)}</dd></div>
              <div className="flex justify-between border-t border-slate-200 pt-2 text-base font-semibold"><dt>Left over each month</dt><dd className={totals.left < 0 ? "text-rose-700" : ""}>{gbp(totals.left)}</dd></div>
            </dl>
            <label className="mt-4 flex items-start gap-3 text-sm"><input type="checkbox" checked={declared} onChange={(e) => setDeclared(e.target.checked)} className="mt-1 h-5 w-5" /><span>I confirm that these figures are true and complete as far as I know. I understand my adviser may ask to see proof.</span></label>
            {err && <p role="alert" className="mt-3 rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{err}</p>}
            <div className="mt-4 flex flex-wrap items-center gap-3">
              <button onClick={() => void send()} disabled={busy || !declared || !lines.some((l) => Number(l.amount) > 0 && l.item.trim())} className="flex items-center gap-2 rounded-lg bg-teal-800 px-5 py-3 font-medium text-white hover:bg-teal-900 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} Send to my adviser</button>
              <span role="status" className="text-sm text-slate-600">{saved === "saving" ? "Saving…" : saved === "saved" ? "Saved" : saved === "error" ? "Not saved" : ""}</span>
            </div>
          </Card>
        </>
      )}
    </>
  );
}
