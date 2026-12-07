import type { ReactNode } from 'react';
import Reveal from '@/components/ui/Reveal';

type Props = {
  eyebrow?: string;
  title: ReactNode;
  description?: ReactNode;
  align?: 'left' | 'center';
  tone?: 'light' | 'dark';
};

export default function SectionHeading({ eyebrow, title, description, align = 'center', tone = 'light' }: Props) {
  const dark = tone === 'dark';
  return (
    <Reveal className={`max-w-2xl ${align === 'center' ? 'mx-auto text-center' : ''}`}>
      {eyebrow && <p className={`eyebrow ${dark ? '!text-accent-400' : ''}`}>{eyebrow}</p>}
      <h2 className={`mt-3 text-3xl font-bold sm:text-4xl ${dark ? 'text-white' : 'text-slate-900'}`}>{title}</h2>
      {description && (
        <p className={`mt-4 text-base leading-relaxed sm:text-lg ${dark ? 'text-slate-400' : 'text-slate-600'}`}>{description}</p>
      )}
    </Reveal>
  );
}
