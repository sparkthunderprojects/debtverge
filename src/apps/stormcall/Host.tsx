import { SoftphoneProvider } from "@/apps/stormcall/lib/SoftphoneProvider";
import { SoftphoneDrawer } from "@/apps/stormcall/components/SoftphoneDrawer";
import { useAuth } from "@/core/auth";
import { useMyProducts } from "@/core/product-hooks";
import type { ReactNode } from "react";

/** Storm Call: the phone. It wraps every app so the softphone is always available, and it is switched on only for firms licensed for it. */
export function StormCallHost({ children }: { children: ReactNode }) {
  const { user } = useAuth();
  const { products } = useMyProducts();
  const enabled = products.some((p) => p.product_key === "voip");
  return (
    <SoftphoneProvider enabled={enabled} userId={user?.id ?? null}>
      {children}
      {enabled && <SoftphoneDrawer />}
    </SoftphoneProvider>
  );
}
