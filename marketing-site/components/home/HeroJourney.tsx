'use client';

import { useEffect, useState } from 'react';
import { CheckCircle2 } from 'lucide-react';
import { icons } from '@/components/ui/Icon';
import type { IconName } from '@/data/products';

const steps: { icon: IconName; title: string; detail: string; meta: string }[] = [
  { icon: 'inbox', title: 'Enquiry', detail: 'First contact, fact-find started', meta: 'LeadVerge' },
  { icon: 'scale', title: 'Assessment', detail: 'Income, spending and debts reviewed', meta: 'QualifyVerge' },
  { icon: 'file', title: 'Arrangement', detail: 'Proposal and creditors’ decision', meta: 'DraftVerge' },
  { icon: 'wallet', title: 'Day to day', detail: 'Cases, payments and conversations', meta: 'DMPVerge' },
];

export default function HeroJourney() {
  const [tick, setTick] = useState(0);
  const [reduced, setReduced] = useState(false);

  useEffect(() => {
    const mq = window.matchMedia('(prefers-reduced-motion: reduce)');
    setReduced(mq.matches);
    const onChange = () => setReduced(mq.matches);
    mq.addEventListener('change', onChange);
    return () => mq.removeEventListener('change', onChange);
  }, []);

  useEffect(() => {
    if (reduced) return;
    const t = window.setInterval(() => setTick((n) => n + 1), 1600);
    return () => window.clearInterval(t);
  }, [reduced]);

  const active = reduced ? -1 : tick % steps.length;

  return (
    <div className="relative mx-auto w-full max-w-md lg:max-w-none">
      <div className="absolute inset-0 rounded-[28px] bg-brand-gradient opacity-20 blur-3xl" aria-hidden />
      <div className="relative rounded-3xl border border-white/10 bg-ink-900/80 p-5 shadow-2xl backdrop-blur sm:p-6">
        <div className="mb-5 flex items-center justify-between">
          <div className="flex items-center gap-2">
            <span className="h-2 w-2 animate-pulse-soft rounded-full bg-emerald-400" />
            <span className="text-xs font-medium text-slate-300">One journey, one record</span>
          </div>
          <span className="rounded-full border border-white/10 px-2.5 py-1 text-[11px] text-slate-400">Illustration</span>
        </div>
        <ol className="relative" aria-label="Enquiry, assessment, arrangement, day to day">
          {steps.map((s, i) => {
            const Icon = icons[s.icon];
            const isActive = i === active;
            const done = active >= 0 && i < active;
            return (
              <li key={s.title} className="relative">
                <div
                  className={`flex items-center gap-4 rounded-2xl border p-3.5 transition-all duration-300 sm:p-4 ${
                    isActive ? 'border-accent-400/50 bg-brand-600/15 shadow-lg shadow-brand-600/20' : 'border-white/[0.08] bg-white/[0.03]'
                  }`}
                >
                  <span
                    className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-xl transition-colors duration-300 ${
                      isActive ? 'bg-brand-gradient text-white' : done ? 'bg-brand-600/25 text-accent-300' : 'bg-ink-700 text-slate-400'
                    }`}
                  >
                    {done ? <CheckCircle2 className="h-5 w-5" /> : <Icon className="h-5 w-5" />}
                  </span>
                  <div className="min-w-0 flex-1">
                    <p className="text-sm font-medium text-white">{s.title}</p>
                    <p className="truncate text-xs text-slate-400">{s.detail}</p>
                  </div>
                  <span className={`shrink-0 text-[11px] font-medium ${isActive ? 'text-accent-300' : 'text-slate-500'}`}>{s.meta}</span>
                </div>
                {i < steps.length - 1 && (
                  <svg className="mx-auto block h-5 w-4" viewBox="0 0 16 20" aria-hidden>
                    <line x1="8" y1="0" x2="8" y2="20" stroke="rgba(148,163,184,0.2)" strokeWidth="1.5" />
                    <line
                      x1="8" y1="0" x2="8" y2="20"
                      stroke={done ? '#22D3EE' : 'rgba(148,163,184,0.35)'}
                      strokeWidth="1.5" strokeDasharray="3 5"
                      className={i === active - 1 ? 'animate-dash' : ''}
                    />
                  </svg>
                )}
              </li>
            );
          })}
        </ol>
      </div>
      <div className="absolute -bottom-6 -left-3 rounded-2xl border border-white/10 bg-ink-800/95 px-4 py-3 shadow-xl backdrop-blur sm:-left-8">
        <p className="text-[11px] font-medium uppercase tracking-wider text-slate-400">Available now</p>
        <p className="mt-0.5 text-xl font-bold text-white">DMPVerge</p>
      </div>
    </div>
  );
}
