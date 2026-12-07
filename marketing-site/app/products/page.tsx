import type { Metadata } from 'next';
import PageHero from '@/components/ui/PageHero';
import ProductGrid from '@/components/home/ProductGrid';
import CtaBanner from '@/components/ui/CtaBanner';

export const metadata: Metadata = {
  title: 'Products',
  description: 'LeadVerge, QualifyVerge, DMPVerge, DraftVerge, IVAVerge, DeskVerge and the Dialer: the DebtVerge suite for debt advice firms.',
  alternates: { canonical: '/products' },
};

export default function ProductsPage() {
  return (
    <>
      <PageHero
        eyebrow="Products"
        title="The DebtVerge suite"
        description="DMPVerge is available today. The rest of the suite is on the way, and each product hands over to the next."
      />
      <ProductGrid />
      <CtaBanner title="Not sure where to start?" description="Tell us how your firm works and we will point you to the right product." cta="Book a demo" />
    </>
  );
}
