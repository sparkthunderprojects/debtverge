import Link from 'next/link';
import { Layers } from 'lucide-react';

export default function Logo({ tone = 'dark' }: { tone?: 'light' | 'dark' }) {
  return (
    <Link href="/" className="group inline-flex items-center gap-2.5" aria-label="DebtVerge home">
      <span className="flex h-9 w-9 items-center justify-center rounded-xl bg-brand-600 shadow-lg shadow-brand-600/30 transition-transform duration-200 group-hover:-rotate-6">
        <Layers className="h-5 w-5 text-white" strokeWidth={2.2} />
      </span>
      <span className={`text-lg font-bold tracking-tight ${tone === 'dark' ? 'text-white' : 'text-slate-900'}`}>DebtVerge</span>
    </Link>
  );
}
