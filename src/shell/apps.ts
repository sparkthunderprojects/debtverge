import { lazy, type ComponentType, type LazyExoticComponent } from "react";

/**
 * The list of apps in this build. Each app is loaded only when it is shown, so
 * adding an app does not make the others heavier. An app is never imported
 * directly by another app; the shell is the only place that knows them all.
 */
export interface AppDef {
  id: string;
  name: string;
  Root: LazyExoticComponent<ComponentType>;
}

export const APPS: AppDef[] = [
  {
    id: "debtverge",
    name: "DebtVerge",
    Root: lazy(() => import("@/apps/debtverge/Root")),
  },
  {
    id: "deskverge",
    name: "DeskVerge",
    Root: lazy(() => import("@/apps/deskverge/Root")),
  },
];

/** The team calendar. It is shown on review.<domain> and on /review, to anyone signed in to a firm. */
export const REVIEW_APP = { Root: lazy(() => import("@/apps/review/Root")) };
export const isReviewAddress = (host: string, path: string) => host.startsWith("review.") || path === "/review" || path.startsWith("/review/");

/** Pages that work without a staff sign-in. `match` returns the route's parameter, or null. */
export interface PublicRoute {
  id: string;
  match: (path: string) => { token?: string } | null;
  Page: LazyExoticComponent<ComponentType<{ token: string }>>;
}

const tokenMatch = (re: RegExp) => (path: string) => {
  const m = path.match(re);
  return m ? { token: m[1] } : null;
};

export const PUBLIC_ROUTES: PublicRoute[] = [
  {
    id: "deskverge-help",
    match: tokenMatch(/^\/help\/([a-f0-9]{32})\/?$/),
    Page: lazy(() => import("@/apps/deskverge/public").then((m) => ({ default: m.HelpFormRoute }))),
  },
  {
    id: "deskverge-portal",
    match: tokenMatch(/^\/help-centre\/([a-f0-9]{32}(?:\/a\/[a-z0-9-]+)?)\/?$/),
    Page: lazy(() => import("@/apps/deskverge/public").then((m) => ({ default: m.PortalRoute }))),
  },
  {
    id: "deskverge-ticket",
    match: tokenMatch(/^\/ticket\/([a-f0-9]{32})\/?$/),
    Page: lazy(() => import("@/apps/deskverge/public").then((m) => ({ default: m.TicketLinkRoute }))),
  },
  {
    id: "debtverge-pay",
    match: tokenMatch(/^\/pay\/([A-Za-z0-9]+)\/?$/),
    Page: lazy(() => import("@/apps/debtverge/public").then((m) => ({ default: m.PayRoute }))),
  },
  {
    id: "debtverge-portal",
    match: tokenMatch(/^\/portal\/([a-f0-9]{64})\/?$/),
    Page: lazy(() => import("@/apps/debtverge/public").then((m) => ({ default: m.PortalRoute }))),
  },
  {
    id: "debtverge-appointment",
    match: tokenMatch(/^\/appt\/([a-f0-9]{64})\/?$/),
    Page: lazy(() => import("@/apps/debtverge/public").then((m) => ({ default: m.AppointmentRoute }))),
  },
  {
    id: "debtverge-sign",
    match: tokenMatch(/^\/sign\/([A-Za-z0-9]+)\/?$/),
    Page: lazy(() => import("@/apps/debtverge/public").then((m) => ({ default: m.SignRoute }))),
  },
];

/** Sign-up is shown to anyone, signed in or not, but only once the session check has finished. */
export const SIGNUP_ROUTE = {
  path: "/debtverge/signup",
  Page: lazy(() => import("@/apps/debtverge/public").then((m) => ({ default: m.SignupRoute }))),
};

/** Used for people who belong to no firm yet, so they are not locked out. */
export const DEFAULT_APP = APPS[0];

export const getApp = (id: string | null | undefined): AppDef | undefined => APPS.find((a) => a.id === id);
