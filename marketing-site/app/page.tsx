import Hero from '@/components/home/Hero';
import ProductGrid from '@/components/home/ProductGrid';
import Journey from '@/components/home/Journey';
import CtaBanner from '@/components/ui/CtaBanner';

export default function HomePage() {
  return (
    <>
      <Hero />
      <ProductGrid />
      <Journey />
      <CtaBanner
        title="See it for yourself"
        description="Book a walkthrough and we will show you how a case moves through DebtVerge."
        cta="Book a demo"
        secondary={{ label: 'See the products', href: '/products' }}
      />
    </>
  );
}
