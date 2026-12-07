import Link from 'next/link';
import { ArrowUpRight } from 'lucide-react';
import { products } from '@/data/products';
import ProductVisual from '@/components/diagrams/ProductVisual';
import StatusTag from '@/components/ui/StatusTag';
import SectionHeading from '@/components/ui/SectionHeading';
import Reveal from '@/components/ui/Reveal';

export default function ProductGrid() {
  return (
    <section id="products" className="bg-slate-50 py-20 sm:py-28">
      <div className="container-x">
        <SectionHeading
          eyebrow="Products"
          title="Everything a debt advice firm runs on"
          description="Use one product or the whole suite. Each one hands over to the next without re-typing, and DeskVerge also works on its own."
        />
        <div className="mt-14 grid gap-6 md:grid-cols-2 lg:grid-cols-3">
          {products.map((p, i) => (
            <Reveal key={p.slug} delay={(i % 3) * 80}>
              <Link
                href={`/products/${p.slug}`}
                className="group flex h-full flex-col overflow-hidden rounded-2xl border border-slate-200 bg-white transition-all duration-300 hover:-translate-y-1 hover:border-brand-200 hover:shadow-xl hover:shadow-brand-600/10"
              >
                <div className="aspect-[16/10] overflow-hidden">
                  <div className="h-full w-full transition-transform duration-500 group-hover:scale-[1.03]">
                    <ProductVisual product={p} />
                  </div>
                </div>
                <div className="flex flex-1 flex-col p-6 sm:p-7">
                  <div className="flex items-center justify-between gap-3">
                    <h3 className="text-xl font-bold text-slate-900">{p.name}</h3>
                    <StatusTag status={p.status} />
                  </div>
                  <p className="mt-2 flex-1 text-slate-600">{p.tagline}</p>
                  <span className="mt-6 inline-flex items-center gap-1.5 text-sm font-medium text-brand-600">
                    Learn more
                    <ArrowUpRight className="h-4 w-4 transition-transform duration-200 group-hover:-translate-y-0.5 group-hover:translate-x-0.5" />
                  </span>
                </div>
              </Link>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  );
}
