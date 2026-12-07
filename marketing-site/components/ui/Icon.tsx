import {
  CalendarCheck, CircleArrowRight, ClipboardList, FileText, FolderOpen, Gavel, Inbox, MessageSquare,
  Mic, NotebookPen, Phone, Repeat, Scale, ShieldCheck, Users, Wallet, Route, type LucideIcon,
} from 'lucide-react';
import type { IconName } from '@/data/products';

export const icons: Record<IconName, LucideIcon> = {
  inbox: Inbox,
  clipboard: ClipboardList,
  handoff: CircleArrowRight,
  scale: Scale,
  route: Route,
  folder: FolderOpen,
  message: MessageSquare,
  wallet: Wallet,
  shield: ShieldCheck,
  file: FileText,
  users: Users,
  gavel: Gavel,
  repeat: Repeat,
  calendar: CalendarCheck,
  phone: Phone,
  mic: Mic,
  notes: NotebookPen,
};
