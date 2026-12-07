import type { ReactNode } from 'react';

type Props = { eyebrow: string; title: ReactNode; description?: ReactNode; children?: ReactNode };

export default function PageHero({ eyebrow, title, description, children }: Props) {
  return (
    <section className="relative overflow-hidden bg-ink-950">
      <div className="grid-bg absolute inset-0" aria-hidden />
      <div className="absolute -top-40 left-1/2 h-[480px] w-[800px] -translate-x-1/2 rounded-full bg-brand-600/20 blur-[120px]" aria-hidden />
      <div className="container-x relative py-20 sm:py-24">
        <div className="max-w-3xl animate-fade-up">
          <span className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/5 px-3 py-1 text-xs font-medium text-accent-300">
            <span className="h-1.5 w-1.5 rounded-full bg-accent-400" />
            {eyebrow}
          </span>
          <h1 className="mt-6 text-4xl font-bold text-white sm:text-5xl lg:text-6xl">{title}</h1>
          {description && <p className="mt-6 max-w-2xl text-lg leading-relaxed text-slate-400">{description}</p>}
          {children}
        </div>
      </div>
    </section>
  );
}
