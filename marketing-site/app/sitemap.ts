import type { MetadataRoute } from 'next';
import { products } from '@/data/products';
import { SITE_URL } from '@/data/company';

export default function sitemap(): MetadataRoute.Sitemap {
  const pages = ['', '/products', '/about', '/book'].map((p) => ({ url: `${SITE_URL}${p}` }));
  const prods = products.map((p) => ({ url: `${SITE_URL}/products/${p.slug}` }));
  return [...pages, ...prods];
}
