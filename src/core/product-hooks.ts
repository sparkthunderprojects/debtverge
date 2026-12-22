import { useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type ProductKey = "dmp_advisor" | "insolvency_advisor" | "voip" | "compliance";
export interface Product { product_key: ProductKey; name: string; description: string }

/** Products this firm is licensed for (enforced in the database too: unlicensed firms cannot read case data). */
export function useMyProducts() {
  const [products, setProducts] = useState<Product[]>([]);
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    let alive = true;
    supabase.rpc("my_products").then(({ data }) => {
      if (!alive) return;
      setProducts((data ?? []) as Product[]);
      setLoading(false);
    });
    return () => { alive = false; };
  }, []);
  return { products, loading };
}

