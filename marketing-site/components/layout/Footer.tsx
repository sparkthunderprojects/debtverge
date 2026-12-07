import Link from 'next/link';
import { Mail } from 'lucide-react';
import Logo from '@/components/layout/Logo';
import { products } from '@/data/products';
import { APP_URL, CONTACT_EMAIL } from '@/data/company';

export default function Footer() {
  const year = new Date().getFullYear();
  return (
    <footer className="border-t border-white/10 bg-ink-950 text-slate-400">
      <div className="container-x grid gap-12 py-16 md:grid-cols-12">
        <div className="md:col-span-5">
          <Logo />
          <p className="mt-4 max-w-sm text-sm leading-relaxed">
            Software for the whole debt advice journey, from first enquiry to final payment.
          </p>
          <a
            href={`mailto:${CONTACT_EMAIL}`}
            className="mt-6 inline-flex items-center gap-2 text-sm text-slate-300 transition hover:text-white"
          >
            <Mail className="h-4 w-4" />
            {CONTACT_EMAIL}
          </a>
        </div>
        <div className="md:col-span-3 md:col-start-7">
          <h3 className="text-sm font-medium text-white">Products</h3>
          <ul className="mt-4 space-y-3 text-sm">
            {products.map((p) => (
              <li key={p.slug}>
                <Link href={`/products/${p.slug}`} className="transition hover:text-white">
                  {p.name}
                </Link>
              </li>
            ))}
          </ul>
        </div>
        <div className="md:col-span-3">
          <h3 className="text-sm font-medium text-white">DebtVerge</h3>
          <ul className="mt-4 space-y-3 text-sm">
            <li><Link href="/about" className="transition hover:text-white">About</Link></li>
            <li><Link href="/book" className="transition hover:text-white">Book a demo</Link></li>
            <li><a href={APP_URL} className="transition hover:text-white">Log in</a></li>
          </ul>
        </div>
      </div>
      <div className="border-t border-white/10">
        <div className="container-x flex flex-col items-start justify-between gap-4 py-6 text-sm sm:flex-row sm:items-center">
          <p>&copy; {year} DebtVerge</p>
          <div className="flex gap-6">
            <Link href="/privacy" className="transition hover:text-white">Privacy</Link>
            <Link href="/terms" className="transition hover:text-white">Terms</Link>
          </div>
        </div>
      </div>
    </footer>
  );
}
