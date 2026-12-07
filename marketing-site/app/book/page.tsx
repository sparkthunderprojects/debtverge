import type { Metadata } from 'next';
import PageHero from '@/components/ui/PageHero';
import BookForm from '@/components/book/BookForm';

export const metadata: Metadata = {
  title: 'Book a demo',
  description: 'Book a DebtVerge walkthrough for your debt advice or DMP firm.',
  alternates: { canonical: '/book' },
};

export default function BookPage() {
  return (
    <>
      <PageHero eyebrow="Book a demo" title="See DebtVerge working" description="Tell us a little about your firm and we will arrange a walkthrough." />
      <section className="bg-slate-50 py-16 sm:py-20">
        <div className="container-x max-w-3xl">
          <BookForm />
        </div>
      </section>
    </>
  );
}
