import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { ArrowLeft, ArrowRight } from 'lucide-react';
import { productBySlug, products } from '@/data/products';
import { SITE_URL } from '@/data/company';
import ProductVisual from '@/components/diagrams/ProductVisual';
import StatusTag from '@/components/ui/StatusTag';
import SectionHeading from '@/components/ui/SectionHeading';
import Reveal from '@/components/ui/Reveal';
import CtaBanner from '@/components/ui/CtaBanner';
import DeskVergePage from '@/components/products/DeskVergePage';

type Params = { slug: string };

export const dynamicParams = false;

export function generateStaticParams(): Params[] {
  return products.map((p) => ({ slug: p.slug }));
}

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { slug } = await params;
  const p = productBySlug(slug);
  if (!p) return {};
  return {
    title: p.name,
    description: p.summary,
    alternates: { canonical: `/products/${p.slug}` },
    openGraph: { title: `${p.name} | DebtVerge`, description: p.summary, url: `${SITE_URL}/products/${p.slug}` },
  };
}

export default async function ProductPage({ params }: { params: Promise<Params> }) {
  const { slug } = await params;
  const product = productBySlug(slug);
  if (!product) notFound();
  if (product.slug === 'deskverge') {
    return <DeskVergePage />;
  }
  const others = products.filter((p) => p.slug !== product.slug);

  const jsonLd = {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    name: product.name,
    description: product.summary,
    applicationCategory: 'BusinessApplication',
    publisher: { '@type': 'Organization', name: 'DebtVerge', url: SITE_URL },
  };

  return (
    <>
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: JSON.stringify(jsonLd) }} />
      <section className="relative overflow-hidden bg-ink-950">
        <div className="grid-bg absolute inset-0" aria-hidden />
        <div className="absolute -top-40 left-1/4 h-[480px] w-[800px] -translate-x-1/2 rounded-full bg-brand-600/20 blur-[120px]" aria-hidden />
        <div className="container-x relative grid items-center gap-12 py-16 sm:py-20 lg:grid-cols-2">
          <div className="animate-fade-up">
            <Link href="/products" className="inline-flex items-center gap-1.5 text-sm text-slate-400 transition hover:text-white">
              <ArrowLeft className="h-4 w-4" />
              All products
            </Link>
            <div className="mt-6 flex items-center gap-3">
              <StatusTag status={product.status} dark />
            </div>
            <h1 className="mt-4 text-5xl font-bold text-white sm:text-6xl">{product.name}</h1>
            <p className="mt-6 max-w-xl text-lg leading-relaxed text-slate-400">{product.summary}</p>
            <div className="mt-10 flex flex-col gap-3 sm:flex-row">
              <Link href="/book" className="btn-primary !px-6 !py-3.5">
                Book a demo
                <ArrowRight className="h-4 w-4" />
              </Link>
            </div>
          </div>
          <div className="animate-fade-up overflow-hidden rounded-3xl border border-white/10 shadow-2xl [animation-delay:120ms]">
            <div className="aspect-[16/10]">
              <ProductVisual product={product} />
            </div>
          </div>
        </div>
      </section>

      <section className="bg-white py-20 sm:py-28">
        <div className="container-x">
          <SectionHeading eyebrow="What it does" title={product.tagline} />
          <div className="mt-14 grid gap-6 md:grid-cols-3">
            {product.features.map((f, i) => (
              <Reveal key={f.title} delay={i * 60} className="card p-6 sm:p-8">
                <h3 className="text-lg font-bold text-slate-900">{f.title}</h3>
                <p className="mt-2 text-slate-600">{f.text}</p>
              </Reveal>
            ))}
          </div>
          {product.standalone && (
            <p className="mx-auto mt-10 max-w-xl text-center text-sm font-medium text-slate-700">
              Available as a standalone product for firms that only need this.
            </p>
          )}
          {product.status === 'Planned' && (
            <p className="mx-auto mt-10 max-w-xl text-center text-sm text-slate-500">
              {product.name} is planned. Book a demo to talk about what you need from it.
            </p>
          )}
        </div>
      </section>

      <section className="bg-slate-50 py-16 sm:py-20">
        <div className="container-x">
          <h2 className="text-xl font-bold text-slate-900">More from DebtVerge</h2>
          <ul className="mt-6 flex flex-wrap gap-3">
            {others.map((p) => (
              <li key={p.slug}>
                <Link href={`/products/${p.slug}`} className="btn-ghost-light">
                  {p.name}
                </Link>
              </li>
            ))}
          </ul>
        </div>
      </section>

      <CtaBanner title="See it for yourself" description="Book a walkthrough and we will show you how it fits your firm." cta="Book a demo" />
    </>
  );
}
