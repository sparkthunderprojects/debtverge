export type ProductStatus = 'Available' | 'Planned' | 'Add-on';
export type IconName =
  | 'inbox' | 'clipboard' | 'handoff' | 'scale' | 'route' | 'folder' | 'message' | 'wallet'
  | 'shield' | 'file' | 'users' | 'gavel' | 'repeat' | 'calendar' | 'phone' | 'mic' | 'notes';

export type Product = {
  slug: string;
  name: string;
  status: ProductStatus;
  tagline: string;
  summary: string;
  features: { title: string; text: string }[];
  flow: { icon: IconName; label: string; sub: string }[];
  next?: string;
  standalone?: boolean;
};

export const products: Product[] = [
  {
    slug: 'leadverge',
    name: 'LeadVerge',
    status: 'Planned',
    tagline: 'First contact, handled properly.',
    summary: 'Capture every enquiry and run the first conversation. Qualified leads move on with nothing re-typed.',
    features: [
      { title: 'Capture every enquiry', text: 'Website, phone and referrals land in one list.' },
      { title: 'Fact-find as you talk', text: 'A short, guided first conversation.' },
      { title: 'Hand off cleanly', text: 'Qualified leads move straight to QualifyVerge.' },
    ],
    flow: [
      { icon: 'inbox', label: 'Enquiry', sub: 'All sources' },
      { icon: 'clipboard', label: 'Fact-find', sub: 'Guided' },
      { icon: 'handoff', label: 'Hand off', sub: 'To QualifyVerge' },
    ],
    next: 'qualifyverge',
  },
  {
    slug: 'qualifyverge',
    name: 'QualifyVerge',
    status: 'Planned',
    tagline: 'The full picture, before the advice.',
    summary: 'Bring income, spending and debts together to support the adviser’s recommendation.',
    features: [
      { title: 'The full picture', text: 'Income, spending and debts in one view.' },
      { title: 'Find the right route', text: 'Supports the choice between a DMP and an IVA.' },
      { title: 'Straight into the case', text: 'Hand over to DMPVerge or DraftVerge.' },
    ],
    flow: [
      { icon: 'wallet', label: 'Income and spending', sub: 'One view' },
      { icon: 'scale', label: 'Route', sub: 'Adviser decides' },
      { icon: 'handoff', label: 'Hand over', sub: 'DMP or IVA' },
    ],
    next: 'dmpverge',
  },
  {
    slug: 'dmpverge',
    name: 'DMPVerge',
    status: 'Available',
    tagline: 'Your whole DMP book, in one place.',
    summary: 'Case management, communications, payments and compliance working together for debt management firms.',
    features: [
      { title: 'Run every case', text: 'Plans, creditors, diary and documents in one place.' },
      { title: 'Talk to clients', text: 'Email, SMS and WhatsApp in one conversation.' },
      { title: 'Stay compliant', text: 'Payments, complaints and vulnerability handled in the platform.' },
    ],
    flow: [
      { icon: 'folder', label: 'Case', sub: 'One record' },
      { icon: 'message', label: 'Conversation', sub: 'Every channel' },
      { icon: 'wallet', label: 'Payments', sub: 'Tracked' },
      { icon: 'shield', label: 'Compliance', sub: 'Built in' },
    ],
  },
  {
    slug: 'draftverge',
    name: 'DraftVerge',
    status: 'Planned',
    tagline: 'From proposal to creditors’ decision.',
    summary: 'Draft the IVA proposal from the client’s case and manage the creditors’ meeting.',
    features: [
      { title: 'Draft proposals', text: 'Build the proposal from the client’s case.' },
      { title: 'Creditors’ meeting', text: 'Manage the decision and record the outcome.' },
      { title: 'Straight into IVAVerge', text: 'An approved IVA moves across ready to run.' },
    ],
    flow: [
      { icon: 'file', label: 'Proposal', sub: 'From the case' },
      { icon: 'gavel', label: 'Creditors’ meeting', sub: 'Outcome recorded' },
      { icon: 'handoff', label: 'Hand over', sub: 'To IVAVerge' },
    ],
    next: 'ivaverge',
  },
  {
    slug: 'ivaverge',
    name: 'IVAVerge',
    status: 'Planned',
    tagline: 'Run every arrangement.',
    summary: 'Manage live IVAs from first payment to completion.',
    features: [
      { title: 'Live IVA management', text: 'Every arrangement in one place.' },
      { title: 'Payments and creditors', text: 'Track what comes in and what goes out.' },
      { title: 'Reviews on time', text: 'Reminders so nothing is missed.' },
    ],
    flow: [
      { icon: 'users', label: 'Arrangement', sub: 'At a glance' },
      { icon: 'wallet', label: 'Payments', sub: 'In and out' },
      { icon: 'calendar', label: 'Reviews', sub: 'On time' },
    ],
  },
  {
    slug: 'dialer',
    name: 'Dialer',
    status: 'Add-on',
    tagline: 'Call from the case.',
    summary: 'A softphone that works inside DMPVerge, so every call belongs to a client.',
    features: [
      { title: 'Call from the case', text: 'Every call starts from a client, so nothing is lost.' },
      { title: 'Recorded and noted', text: 'Recordings, notes and outcomes saved with the case.' },
      { title: 'Works with DMPVerge', text: 'An add-on for firms on the platform.' },
    ],
    flow: [
      { icon: 'phone', label: 'Call', sub: 'From the case' },
      { icon: 'mic', label: 'Recorded', sub: 'With the case' },
      { icon: 'notes', label: 'Wrap-up', sub: 'Outcome saved' },
    ],
  },
  {
    slug: 'deskverge',
    name: 'DeskVerge',
    status: 'Planned',
    tagline: 'Customer service, without the chaos.',
    summary:
      'A customer service desk for your team. Use it on its own, or alongside DMPVerge so every client conversation sits next to their case.',
    standalone: true,
    features: [
      { title: 'One shared inbox', text: 'Every customer message in one place.' },
      { title: 'Nothing gets lost', text: 'Every request has an owner and a status.' },
      { title: 'Standalone or connected', text: 'Works without DMPVerge, and better with it.' },
    ],
    flow: [
      { icon: 'inbox', label: 'Inbox', sub: 'Every channel' },
      { icon: 'clipboard', label: 'Ticket', sub: 'Owned and tracked' },
      { icon: 'message', label: 'Reply', sub: 'Resolved' },
    ],
  },
];

export const productBySlug = (slug: string) => products.find((p) => p.slug === slug);

export const journey = [
  { title: 'Enquiry', text: 'First contact and fact-find.', product: 'leadverge' },
  { title: 'Assessment', text: 'The full picture and the right route.', product: 'qualifyverge' },
  { title: 'Arrangement', text: 'Proposals and creditors’ decisions.', product: 'draftverge' },
  { title: 'Day to day', text: 'Run every plan and arrangement.', product: 'dmpverge' },
];
