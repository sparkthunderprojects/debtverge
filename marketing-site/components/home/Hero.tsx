import Link from 'next/link';
import { ArrowRight } from 'lucide-react';
import HeroJourney from '@/components/home/HeroJourney';

export default function Hero() {
  return (
    <section className="relative overflow-hidden bg-ink-950">
      <div className="grid-bg absolute inset-0 [mask-image:radial-gradient(ellipse_at_center,black_40%,transparent_80%)]" aria-hidden />
      <div className="absolute -left-40 top-0 h-[480px] w-[480px] rounded-full bg-brand-600/25 blur-[120px]" aria-hidden />
      <div className="absolute -right-20 bottom-0 h-[380px] w-[380px] rounded-full bg-accent-400/15 blur-[120px]" aria-hidden />
      <div className="container-x relative grid items-center gap-16 pb-24 pt-16 sm:pt-20 lg:grid-cols-2 lg:gap-12 lg:pb-32 lg:pt-24">
        <div className="animate-fade-up">
          <span className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/5 px-3 py-1.5 text-xs font-medium text-accent-300">
            <span className="h-1.5 w-1.5 rounded-full bg-accent-400" />
            For debt advice and DMP firms
          </span>
          <h1 className="mt-6 text-5xl font-bold text-white sm:text-6xl xl:text-7xl">
            From first enquiry
            <span className="block text-gradient pb-2">to final payment.</span>
          </h1>
          <p className="mt-6 max-w-xl text-lg leading-relaxed text-slate-400">
            Software for the whole debt advice journey, built so your team works from one record instead of five systems.
          </p>
          <div className="mt-10 flex flex-col gap-3 sm:flex-row">
            <Link href="/book" className="btn-primary !px-6 !py-3.5">
              Book a demo
              <ArrowRight className="h-4 w-4" />
            </Link>
            <Link href="/products" className="btn-ghost-dark !px-6 !py-3.5">
              See the products
            </Link>
          </div>
        </div>
        <div className="animate-fade-up [animation-delay:120ms]">
          <HeroJourney />
        </div>
      </div>
    </section>
  );
}
