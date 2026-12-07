import { useState } from "react";
import { useRouting, routeCase } from "@/apps/debtverge/lib/routing-hooks";

// Send a case to a group: automatic groups hand it to the best available adviser, manual groups queue it for someone to take.
export function RouteToGroup({ caseId, onRouted }: { caseId: string; onRouted: () => void }) {
  const { groups } = useRouting();
  const [note, setNote] = useState<string | null>(null);
  const active = groups.filter((g) => g.is_active);
  if (active.length === 0) return null;
  async function go(groupId: string) {
    if (!groupId) return;
    const r = await routeCase(caseId, groupId);
    setNote(r.error ?? (r.queued ? "Waiting in the group queue." : "Assigned."));
    if (!r.error) onRouted();
  }
  return (
    <div className="flex items-center gap-1.5">
      <select value="" onChange={(e) => void go(e.target.value)} aria-label="Route to group"
        className="rounded-lg border border-slate-200 bg-white px-1.5 py-1.5 text-xs dark:border-slate-600 dark:bg-slate-900">
        <option value="">Route to group…</option>
        {active.map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
      </select>
      {note && <span className="text-[10px] text-slate-500">{note}</span>}
    </div>
  );
}
