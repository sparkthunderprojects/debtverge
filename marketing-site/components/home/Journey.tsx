import Link from 'next/link';
import { journey, productBySlug } from '@/data/products';
import SectionHeading from '@/components/ui/SectionHeading';
import Reveal from '@/components/ui/Reveal';

export default function Journey() {
  return (
    <section className="bg-white py-20 sm:py-28">
      <div className="container-x">
        <SectionHeading
          eyebrow="The journey"
          title="One client, one record, start to finish"
          description="Every stage hands over to the next, so nothing is typed twice."
        />
        <div className="relative mt-16">
          <div className="absolute left-0 right-0 top-6 hidden h-px bg-gradient-to-r from-brand-600 via-accent-400 to-transparent lg:block" aria-hidden />
          <ol className="relative grid gap-10 md:grid-cols-2 lg:grid-cols-4 lg:gap-6">
            {journey.map((s, i) => {
              const p = productBySlug(s.product);
              return (
                <Reveal key={s.title} as="li" delay={i * 60} className="relative">
                  <span className="relative flex h-12 w-12 items-center justify-center rounded-2xl bg-ink-950 text-sm font-bold text-white ring-8 ring-white">
                    0{i + 1}
                  </span>
                  <h3 className="mt-6 text-xl font-bold text-slate-900">{s.title}</h3>
                  <p className="mt-3 text-slate-600">{s.text}</p>
                  {p && (
                    <Link href={`/products/${p.slug}`} className="mt-3 inline-block text-sm font-medium text-brand-600 hover:text-brand-700">
                      {p.name}
                    </Link>
                  )}
                </Reveal>
              );
            })}
          </ol>
        </div>
      </div>
    </section>
  );
}
