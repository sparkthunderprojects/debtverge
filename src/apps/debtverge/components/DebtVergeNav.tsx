import { useRef, useState, useEffect } from "react";
import { Bell, Sparkles } from "lucide-react";
import { useTheme } from "@/core/theme";
import { supabase } from "@/core/supabase";
import { ClientSearch } from "@/apps/debtverge/components/ClientSearch";

export interface DebtVergeNavProps {
  appName: string;
  onOpenCase?: (caseId: string) => void;
  screen?: "clients" | "payments" | "compliance" | null;
  onOpenScreen?: (screen: "clients" | "payments" | "compliance") => void;
  showCompliance?: boolean;
  onAskAI?: () => void;
}

export function DebtVergeNav({ onAskAI, onOpenCase }: DebtVergeNavProps) {
  const { theme } = useTheme();
  const [notifOpen, setNotifOpen] = useState(false);
  const [notifCount, setNotifCount] = useState(0);
  const ref = useRef<HTMLDivElement>(null);
  const dark = theme === "dark";

  useEffect(() => {
    const handler = (e: MouseEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) {
        setNotifOpen(false);
      }
    };
    document.addEventListener("mousedown", handler);
    return () => document.removeEventListener("mousedown", handler);
  }, []);

  useEffect(() => {
    supabase
      .from("notifications")
      .select("id", { count: "exact", head: true })
      .eq("read", false)
      .limit(1)
      .then(({ count }) => setNotifCount(count ?? 0), () => setNotifCount(0));
  }, []);

  const iconBtn = `flex h-8 w-8 items-center justify-center rounded-lg transition-colors ${
    dark ? "text-slate-300 hover:bg-slate-800" : "text-slate-600 hover:bg-slate-100"
  }`;

  return (
    <div
      ref={ref}
      className={`sticky top-0 z-[60] flex h-12 shrink-0 items-center justify-between gap-3 border-b px-3 backdrop-blur-md sm:px-4 ${
        dark ? "border-slate-700 bg-slate-900/95" : "border-slate-200 bg-white/95"
      }`}
    >
      {onOpenCase && <ClientSearch onOpenCase={onOpenCase} />}

      <div className="flex items-center gap-1">
        {onAskAI && <button onClick={onAskAI} className="btn btn-secondary px-2.5 py-1.5 text-xs" title="Ask AI"><Sparkles className="h-3.5 w-3.5" /> Ask AI</button>}
        <div className="relative">
          <button
            onClick={() => { setNotifOpen((o) => !o); }}
            className={`relative ${iconBtn}`}
            title="Notifications"
            aria-label="Notifications"
          >
            <Bell className="h-4 w-4" />
            {notifCount > 0 && (
              <span className="absolute -right-0.5 -top-0.5 flex h-4 min-w-4 items-center justify-center rounded-full bg-red-500 px-1 text-[9px] font-bold text-white">
                {notifCount > 9 ? "9+" : notifCount}
              </span>
            )}
          </button>
          {notifOpen && (
            <div className={`absolute right-0 top-10 z-50 w-72 rounded-2xl border p-4 shadow-2xl ${dark ? "border-slate-700 bg-slate-800" : "border-slate-200 bg-white"}`}>
              <p className={`mb-2 text-sm font-semibold ${dark ? "text-slate-100" : "text-slate-900"}`}>Notifications</p>
              <p className={`text-xs ${dark ? "text-slate-400" : "text-slate-500"}`}>
                {notifCount === 0 ? "You're all caught up." : `You have ${notifCount} unread notification${notifCount > 1 ? "s" : ""}.`}
              </p>
            </div>
          )}
        </div>

      </div>
    </div>
  );
}
