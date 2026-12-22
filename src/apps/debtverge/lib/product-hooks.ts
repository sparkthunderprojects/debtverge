import type { WorkspaceViewMode } from "@/core/types";

import type { Product, ProductKey } from "@/core/product-hooks";
export { useMyProducts } from "@/core/product-hooks";
export type { Product, ProductKey } from "@/core/product-hooks";

export const PRODUCT_NAME: Record<ProductKey, string> = { dmp_advisor: "DMP Advisor", insolvency_advisor: "Insolvency Advisor", voip: "Phone", compliance: "Call compliance" };

/** Workspace views a firm may use, based on its licences. */
export function allowedViewModes(products: Product[]): WorkspaceViewMode[] {
  const keys = new Set(products.map((p) => p.product_key));
  const modes: WorkspaceViewMode[] = [];
  if (keys.has("dmp_advisor")) modes.push("dmp");
  if (keys.has("insolvency_advisor")) modes.push("iva");
  if (modes.length > 1) modes.push("all");
  return modes;
}
