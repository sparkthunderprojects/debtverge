import { LifeBuoy, ShieldAlert } from "lucide-react";
import { useCaseHelpdesk } from "@/core/helpdesk-link-hooks";

/** The client's helpdesk tickets, when the firm also uses DeskVerge and this person may see them. Renders nothing otherwise. */
export function HelpdeskTicketsPanel({ caseId }: { caseId: string | null }) {
  const hd = useCaseHelpdesk(caseId);
  if (!hd || hd.total === 0) return null;
  return (
    <div className="mx-3 mt-2 rounded-lg border border-slate-200 bg-white p-3 text-xs dark:border-slate-700 dark:bg-slate-900">
      <p className="flex items-center gap-1.5 font-bold text-slate-800 dark:text-slate-100">
        <LifeBuoy className="h-3.5 w-3.5" />Helpdesk tickets
        <span className="font-normal text-slate-500">{hd.open} open of {hd.total}</span>
      </p>
      <ul className="mt-2 space-y-1">
        {hd.tickets.slice(0, 5).map((t) => (
          <li key={t.id}>
            <a href={`/app/deskverge?ticket=${t.id}`} className="flex items-center gap-2 rounded px-1.5 py-1 hover:bg-slate-50 dark:hover:bg-slate-800">
              <span className="text-slate-400">#{t.number}</span>
              <span className={`min-w-0 flex-1 truncate ${t.solved ? "text-slate-400" : "font-medium text-slate-800 dark:text-slate-100"}`}>{t.subject}</span>
              {t.complaint && <ShieldAlert className={`h-3.5 w-3.5 ${t.complaint === "unhappy" ? "text-amber-500" : "text-rose-500"}`} />}
              <span className="text-slate-500">{t.solved ? "Solved" : t.status_key.replace(/_/g, " ")}</span>
            </a>
          </li>
        ))}
      </ul>
    </div>
  );
}
