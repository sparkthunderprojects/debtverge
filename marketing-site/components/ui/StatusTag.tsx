import type { ProductStatus } from '@/data/products';

const styles: Record<ProductStatus, string> = {
  Available: 'bg-emerald-500/15 text-emerald-600 ring-emerald-500/30',
  Planned: 'bg-slate-100 text-slate-600 ring-slate-300',
  'Add-on': 'bg-brand-50 text-brand-700 ring-brand-200',
};

export default function StatusTag({ status, dark = false }: { status: ProductStatus; dark?: boolean }) {
  const cls = dark
    ? status === 'Available'
      ? 'bg-emerald-400/15 text-emerald-300 ring-emerald-400/30'
      : status === 'Add-on'
        ? 'bg-accent-400/15 text-accent-300 ring-accent-400/30'
        : 'bg-white/10 text-slate-300 ring-white/20'
    : styles[status];
  return <span className={`inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium ring-1 ring-inset ${cls}`}>{status}</span>;
}
