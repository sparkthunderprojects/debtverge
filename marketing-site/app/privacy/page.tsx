import type { Metadata } from 'next';
import PageHero from '@/components/ui/PageHero';

export const metadata: Metadata = {
  title: 'Privacy policy',
  robots: { index: false, follow: true },
  alternates: { canonical: '/privacy' },
};

export default function Page() {
  return (
    <>
      <PageHero eyebrow="Legal" title="Privacy policy" />
      <section className="bg-white py-16 sm:py-20">
        <div className="container-x max-w-3xl">
          <p className="text-slate-600">
            This page is a placeholder. The full privacy policy will be published here before DebtVerge is open to enquiries.
          </p>
        </div>
      </section>
    </>
  );
}
