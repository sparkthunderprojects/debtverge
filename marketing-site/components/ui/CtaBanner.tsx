import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import Reveal from '@/components/ui/Reveal';

type Props = {
  title: string;
  description?: string;
  cta: string;
  href?: string;
  secondary?: { label: string; href: string };
};

export default function CtaBanner({ title, description, cta, href = '/book', secondary }: Props) {
  return (
    <section className="bg-white py-20 sm:py-24">
      <div className="container-x">
        <Reveal className="relative overflow-hidden rounded-3xl bg-ink-950 px-6 py-16 text-center sm:px-12 sm:py-20">
          <div className="grid-bg absolute inset-0" aria-hidden />
          <div className="absolute -bottom-32 left-1/2 h-72 w-[640px] -translate-x-1/2 rounded-full bg-accent-400/20 blur-[100px]" aria-hidden />
          <div className="relative mx-auto max-w-2xl">
            <h2 className="text-3xl font-bold text-white sm:text-5xl">{title}</h2>
            {description && <p className="mt-5 text-lg text-slate-400">{description}</p>}
            <div className="mt-10 flex flex-col justify-center gap-3 sm:flex-row">
              <Link href={href} className="btn-primary !px-6 !py-3.5">
                {cta}
                <ArrowRight className="h-4 w-4" />
              </Link>
              {secondary && (
                <Link href={secondary.href} className="btn-ghost-dark !px-6 !py-3.5">
                  {secondary.label}
                </Link>
              )}
            </div>
          </div>
        </Reveal>
      </div>
    </section>
  );
}
