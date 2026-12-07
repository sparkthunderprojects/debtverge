import type { Metadata } from 'next';
import PageHero from '@/components/ui/PageHero';
import SectionHeading from '@/components/ui/SectionHeading';
import Reveal from '@/components/ui/Reveal';
import CtaBanner from '@/components/ui/CtaBanner';

export const metadata: Metadata = {
  title: 'About',
  description: 'DebtVerge builds software for debt advice and debt management firms.',
  alternates: { canonical: '/about' },
};

const points = [
  { title: 'Made for debt advice', text: 'Built around DMPs and IVAs, not adapted from a general-purpose CRM.' },
  { title: 'One record', text: 'A client’s case, conversations and payments live in one place.' },
  { title: 'Step by step', text: 'DMPVerge is available now. The rest of the suite is being built to hand over to it.' },
];

export default function AboutPage() {
  return (
    <>
      <PageHero
        eyebrow="About"
        title="Software for the whole debt advice journey"
        description="DebtVerge is a platform for debt advice and debt management firms, from first enquiry to final payment."
      />
      <section className="bg-white py-20 sm:py-28">
        <div className="container-x">
          <SectionHeading eyebrow="What we believe" title="Less re-typing, fewer mistakes" />
          <div className="mt-14 grid gap-6 md:grid-cols-3">
            {points.map((p, i) => (
              <Reveal key={p.title} delay={i * 60} className="card p-6 sm:p-8">
                <h3 className="text-lg font-bold text-slate-900">{p.title}</h3>
                <p className="mt-2 text-slate-600">{p.text}</p>
              </Reveal>
            ))}
          </div>
        </div>
      </section>
      <CtaBanner title="Talk to us" description="Tell us how your firm works today." cta="Book a demo" />
    </>
  );
}
