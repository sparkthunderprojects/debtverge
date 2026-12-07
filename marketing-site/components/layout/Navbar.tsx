'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { ArrowRight, Menu, X } from 'lucide-react';
import Logo from '@/components/layout/Logo';
import { APP_URL } from '@/data/company';

const links = [
  { href: '/products', label: 'Products' },
  { href: '/about', label: 'About' },
];

export default function Navbar() {
  const [open, setOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);
  const pathname = usePathname();

  useEffect(() => setOpen(false), [pathname]);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 8);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    document.body.style.overflow = open ? 'hidden' : '';
    return () => {
      document.body.style.overflow = '';
    };
  }, [open]);

  const isActive = (href: string) => pathname === href || pathname.startsWith(`${href}/`);

  return (
    <header
      className={`sticky top-0 z-50 border-b transition-colors duration-200 ${
        scrolled || open ? 'border-white/10 bg-ink-950/90 backdrop-blur-xl' : 'border-transparent bg-ink-950'
      }`}
    >
      <nav className="container-x flex h-16 items-center justify-between lg:h-[72px]" aria-label="Main">
        <Logo />
        <ul className="hidden items-center gap-1 md:flex">
          {links.map((l) => (
            <li key={l.href}>
              <Link
                href={l.href}
                aria-current={isActive(l.href) ? 'page' : undefined}
                className={`rounded-lg px-4 py-2 text-sm font-medium transition-colors ${
                  isActive(l.href) ? 'text-white' : 'text-slate-400 hover:text-white'
                }`}
              >
                {l.label}
              </Link>
            </li>
          ))}
          <li>
            <a href={APP_URL} className="rounded-lg px-4 py-2 text-sm font-medium text-slate-400 transition-colors hover:text-white">
              Log in
            </a>
          </li>
        </ul>
        <div className="flex items-center gap-2">
          <Link href="/book" className="btn-primary hidden !py-2.5 sm:inline-flex">
            Book a demo
            <ArrowRight className="h-4 w-4" />
          </Link>
          <button
            type="button"
            onClick={() => setOpen((o) => !o)}
            className="inline-flex h-10 w-10 items-center justify-center rounded-xl border border-white/10 text-white transition hover:bg-white/10 md:hidden"
            aria-label={open ? 'Close menu' : 'Open menu'}
            aria-expanded={open}
          >
            {open ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
          </button>
        </div>
      </nav>

      {open && (
        <div className="h-[calc(100vh-64px)] border-t border-white/10 bg-ink-950 md:hidden">
          <ul className="container-x flex flex-col gap-1 py-6">
            {links.map((l, i) => (
              <li key={l.href} className="animate-fade-up" style={{ animationDelay: `${i * 40}ms` }}>
                <Link
                  href={l.href}
                  className={`block rounded-xl px-4 py-4 text-lg font-medium transition-colors ${
                    isActive(l.href) ? 'bg-white/5 text-white' : 'text-slate-300 hover:bg-white/5 hover:text-white'
                  }`}
                >
                  {l.label}
                </Link>
              </li>
            ))}
            <li className="animate-fade-up" style={{ animationDelay: '80ms' }}>
              <a href={APP_URL} className="block rounded-xl px-4 py-4 text-lg font-medium text-slate-300 hover:bg-white/5 hover:text-white">
                Log in
              </a>
            </li>
            <li className="mt-4 animate-fade-up" style={{ animationDelay: '160ms' }}>
              <Link href="/book" className="btn-primary w-full !py-4 text-base">
                Book a demo
                <ArrowRight className="h-4 w-4" />
              </Link>
            </li>
          </ul>
        </div>
      )}
    </header>
  );
}
