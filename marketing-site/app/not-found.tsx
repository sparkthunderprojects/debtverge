import Link from 'next/link';
import { ArrowRight } from 'lucide-react';

export default function NotFound() {
  return (
    <section className="bg-ink-950 py-28">
      <div className="container-x text-center">
        <p className="text-sm font-medium text-accent-300">404</p>
        <h1 className="mt-4 text-4xl font-bold text-white sm:text-5xl">Page not found</h1>
        <p className="mt-4 text-slate-400">That page does not exist or has moved.</p>
        <Link href="/" className="btn-primary mt-10 !px-6 !py-3.5">
          Back to home
          <ArrowRight className="h-4 w-4" />
        </Link>
      </div>
    </section>
  );
}
