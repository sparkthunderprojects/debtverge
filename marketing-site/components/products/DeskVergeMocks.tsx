import { BookOpen, Check, Clock, Inbox, MessageCircle, Paperclip, Search, Send, Tags } from 'lucide-react';

function Window({ title, children, className = '' }: { title: string; children: React.ReactNode; className?: string }) {
  return (
    <div className={`overflow-hidden rounded-2xl border border-slate-200 bg-white shadow-2xl shadow-ink-950/20 ${className}`} role="img" aria-label={`${title}, illustration with example data`}>
      <div className="flex items-center gap-2 border-b border-slate-100 bg-slate-50 px-4 py-3" aria-hidden>
        <span className="h-2.5 w-2.5 rounded-full bg-slate-300" />
        <span className="h-2.5 w-2.5 rounded-full bg-slate-300" />
        <span className="h-2.5 w-2.5 rounded-full bg-slate-300" />
        <span className="ml-3 text-xs font-medium text-slate-500">{title}</span>
      </div>
      <div aria-hidden>{children}</div>
    </div>
  );
}

const tickets = [
  { who: 'A. Murray', subject: 'Question about my last statement', status: 'Open', tone: 'bg-brand-50 text-brand-700', time: '2m', active: true },
  { who: 'S. Okafor', subject: 'Change my payment date', status: 'Pending', tone: 'bg-amber-50 text-amber-700', time: '41m' },
  { who: 'L. Brown', subject: 'Request for a copy of my plan', status: 'Open', tone: 'bg-brand-50 text-brand-700', time: '1h' },
  { who: 'J. Patel', subject: 'Thank you for your help', status: 'Solved', tone: 'bg-emerald-50 text-emerald-700', time: 'Yesterday' },
];

export function InboxMock() {
  return (
    <Window title="DeskVerge · Inbox">
      <div className="grid grid-cols-[1fr] text-left sm:grid-cols-[42%_1fr]">
        <div className="border-b border-slate-100 sm:border-b-0 sm:border-r">
          <div className="flex items-center gap-2 border-b border-slate-100 px-4 py-3 text-xs text-slate-400">
            <Search className="h-3.5 w-3.5" /> Search tickets
          </div>
          <ul>
            {tickets.map((t) => (
              <li key={t.subject} className={`border-b border-slate-100 px-4 py-3 ${t.active ? 'bg-brand-50/60' : ''}`}>
                <div className="flex items-center justify-between gap-2">
                  <span className="text-xs font-semibold text-slate-900">{t.who}</span>
                  <span className="text-[11px] text-slate-400">{t.time}</span>
                </div>
                <p className="mt-0.5 truncate text-xs text-slate-600">{t.subject}</p>
                <span className={`mt-1.5 inline-block rounded-full px-2 py-0.5 text-[10px] font-medium ${t.tone}`}>{t.status}</span>
              </li>
            ))}
          </ul>
        </div>
        <div className="hidden flex-col sm:flex">
          <div className="border-b border-slate-100 px-4 py-3">
            <p className="text-xs font-semibold text-slate-900">Question about my last statement</p>
            <p className="mt-0.5 text-[11px] text-slate-400">A. Murray · Email · Assigned to Priya</p>
          </div>
          <div className="flex-1 space-y-3 bg-slate-50/60 p-4">
            <div className="max-w-[85%] rounded-xl rounded-tl-sm border border-slate-200 bg-white p-3 text-xs text-slate-700">
              Hi, could you explain the fee on my statement this month?
            </div>
            <div className="ml-auto max-w-[85%] rounded-xl rounded-tr-sm bg-brand-600 p-3 text-xs text-white">
              Of course. I am checking this now and will reply today.
            </div>
            <div className="max-w-[85%] rounded-xl border border-amber-200 bg-amber-50 p-3 text-xs text-amber-800">
              Private note: check with the payments team.
            </div>
          </div>
          <div className="flex items-center gap-2 border-t border-slate-100 px-4 py-3 text-xs text-slate-400">
            <Paperclip className="h-3.5 w-3.5" />
            <span className="flex-1">Write a reply</span>
            <Send className="h-3.5 w-3.5 text-brand-600" />
          </div>
        </div>
      </div>
    </Window>
  );
}

const articles = ['Understanding your statement', 'Changing your payment date', 'What to do if your income changes'];

export function HelpCentreMock() {
  return (
    <Window title="Help centre">
      <div className="p-6 text-left">
        <div className="flex items-center gap-2 text-brand-600">
          <BookOpen className="h-4 w-4" />
          <span className="text-xs font-semibold">How can we help?</span>
        </div>
        <div className="mt-3 flex items-center gap-2 rounded-xl border border-slate-200 px-3 py-2.5 text-xs text-slate-400">
          <Search className="h-3.5 w-3.5" /> Search articles
        </div>
        <ul className="mt-4 divide-y divide-slate-100 rounded-xl border border-slate-200">
          {articles.map((a) => (
            <li key={a} className="flex items-center justify-between px-3 py-2.5 text-xs text-slate-700">
              {a}
              <span className="text-slate-300">›</span>
            </li>
          ))}
        </ul>
        <p className="mt-4 flex items-center gap-2 text-xs text-slate-500">
          <MessageCircle className="h-3.5 w-3.5" /> Can’t find it? Send us a message.
        </p>
      </div>
    </Window>
  );
}

const bars = [38, 52, 44, 66, 58, 72, 49];
const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

export function ReportsMock() {
  return (
    <Window title="Reports">
      <div className="p-6 text-left">
        <div className="grid grid-cols-3 gap-3">
          {[
            ['New', '128', Inbox],
            ['Solved', '117', Check],
            ['Waiting', '11', Clock],
          ].map(([l, v, Icon]) => {
            const I = Icon as typeof Inbox;
            return (
              <div key={l as string} className="rounded-xl border border-slate-200 p-3">
                <I className="h-3.5 w-3.5 text-brand-600" />
                <p className="mt-2 text-lg font-bold text-slate-900">{v as string}</p>
                <p className="text-[11px] text-slate-500">{l as string}</p>
              </div>
            );
          })}
        </div>
        <div className="mt-5 flex h-28 items-end gap-2 rounded-xl border border-slate-200 p-3">
          {bars.map((h, i) => (
            <div key={i} className="flex h-full flex-1 flex-col items-center justify-end gap-1">
              <div className="w-full rounded-t-md bg-brand-gradient" style={{ height: `${h}%` }} />
              <span className="text-[9px] text-slate-400">{days[i]}</span>
            </div>
          ))}
        </div>
        <p className="mt-3 flex items-center gap-2 text-[11px] text-slate-400">
          <Tags className="h-3 w-3" /> Example data
        </p>
      </div>
    </Window>
  );
}
