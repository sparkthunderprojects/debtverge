import Link from 'next/link';
import {
  ArrowLeft, ArrowRight, BookOpen, ChartColumn, Inbox, MessageCircle, Palette, UserRound, Users, Workflow,
} from 'lucide-react';
import StatusTag from '@/components/ui/StatusTag';
import SectionHeading from '@/components/ui/SectionHeading';
import Reveal from '@/components/ui/Reveal';
import CtaBanner from '@/components/ui/CtaBanner';
import { HelpCentreMock, InboxMock, ReportsMock } from '@/components/products/DeskVergeMocks';

const groups = [
  { icon: Inbox, title: 'Inbox and tickets', items: ['Email, web forms and chat in one inbox', 'Search across everything', 'Saved replies for common answers'] },
  { icon: MessageCircle, title: 'Live chat', items: ['Chat with visitors from your site', 'Hand a chat to a colleague', 'Every chat saved as a ticket'] },
  { icon: BookOpen, title: 'Help centre', items: ['Articles customers can search', 'A portal to follow their requests', 'Public or sign-in only'] },
  { icon: Users, title: 'Teams and routing', items: ['Groups for each department', 'Working hours and availability', 'Requests routed to the right team'] },
  { icon: Workflow, title: 'Automation', items: ['Rules that update or reply for you', 'Your own statuses and fields', 'Saved views for each team'] },
  { icon: UserRound, title: 'Customer context', items: ['Full history on every request', 'Everything about the customer in view', 'Linked to their case in DMPVerge'] },
  { icon: ChartColumn, title: 'Reports', items: ['Team and individual performance', 'Volumes, waiting times and tags', 'Help centre article insights'] },
  { icon: Palette, title: 'Your brand', items: ['Your logo, colours and domain', 'Roles and permissions per person', 'Control who can see what'] },
];

const steps = [
  { title: 'It arrives', text: 'By email, form or chat, it becomes a ticket.' },
  { title: 'It is routed', text: 'The right team and person pick it up.' },
  { title: 'It is answered', text: 'Replies, notes and files stay on the ticket.' },
  { title: 'It is reviewed', text: 'Reports show what is working and what is not.' },
];

export default function DeskVergePage() {
  return (
    <>
      <section className="relative overflow-hidden bg-ink-950">
        <div className="grid-bg absolute inset-0" aria-hidden />
        <div className="absolute -top-40 left-1/4 h-[480px] w-[800px] -translate-x-1/2 rounded-full bg-brand-600/20 blur-[120px]" aria-hidden />
        <div className="container-x relative grid items-center gap-12 py-16 sm:py-20 lg:grid-cols-[0.9fr_1.1fr]">
          <div className="animate-fade-up">
            <Link href="/products" className="inline-flex items-center gap-1.5 text-sm text-slate-400 transition hover:text-white">
              <ArrowLeft className="h-4 w-4" />
              All products
            </Link>
            <div className="mt-6 flex items-center gap-3">
              <StatusTag status="Planned" dark />
              <span className="rounded-full bg-accent-400/15 px-2.5 py-0.5 text-xs font-medium text-accent-300 ring-1 ring-inset ring-accent-400/30">
                Also standalone
              </span>
            </div>
            <h1 className="mt-4 text-5xl font-bold text-white sm:text-6xl">DeskVerge</h1>
            <p className="mt-6 max-w-xl text-lg leading-relaxed text-slate-400">
              A customer service desk for your whole team. Use it on its own, or alongside DMPVerge so every client conversation sits next to their case.
            </p>
            <div className="mt-10 flex flex-col gap-3 sm:flex-row">
              <Link href="/book" className="btn-primary !px-6 !py-3.5">
                Book a demo
                <ArrowRight className="h-4 w-4" />
              </Link>
              <a href="#features" className="btn-ghost-dark !px-6 !py-3.5">See what it covers</a>
            </div>
          </div>
          <div className="animate-fade-up [animation-delay:120ms]">
            <InboxMock />
            <p className="mt-3 text-center text-xs text-slate-500">Illustration with example data</p>
          </div>
        </div>
      </section>

      <section id="features" className="bg-white py-20 sm:py-28">
        <div className="container-x">
          <SectionHeading
            eyebrow="What it covers"
            title="Everything a service team needs, in one desk"
            description="DeskVerge is planned. This is the scope we are building towards."
          />
          <div className="mt-14 grid gap-6 md:grid-cols-2 lg:grid-cols-4">
            {groups.map((g, i) => (
              <Reveal key={g.title} delay={(i % 4) * 60} className="card p-6">
                <span className="flex h-11 w-11 items-center justify-center rounded-xl bg-brand-50 text-brand-600">
                  <g.icon className="h-5 w-5" />
                </span>
                <h3 className="mt-5 text-lg font-bold text-slate-900">{g.title}</h3>
                <ul className="mt-3 space-y-2 text-sm text-slate-600">
                  {g.items.map((it) => (
                    <li key={it} className="flex gap-2">
                      <span className="mt-2 h-1 w-1 shrink-0 rounded-full bg-brand-500" />
                      {it}
                    </li>
                  ))}
                </ul>
              </Reveal>
            ))}
          </div>
        </div>
      </section>

      <section className="bg-slate-50 py-20 sm:py-28">
        <div className="container-x grid items-center gap-12 lg:grid-cols-2">
          <div>
            <SectionHeading align="left" eyebrow="Help centre" title="Let customers find the answer first" description="Publish articles and give customers a portal to follow their requests." />
            <ul className="mt-8 space-y-3 text-slate-600">
              <li className="flex gap-3"><span className="mt-2.5 h-1.5 w-1.5 shrink-0 rounded-full bg-brand-500" />Searchable articles in your own branding</li>
              <li className="flex gap-3"><span className="mt-2.5 h-1.5 w-1.5 shrink-0 rounded-full bg-brand-500" />A portal where customers see their tickets</li>
              <li className="flex gap-3"><span className="mt-2.5 h-1.5 w-1.5 shrink-0 rounded-full bg-brand-500" />Open to everyone, or only to signed-in customers</li>
            </ul>
          </div>
          <Reveal><HelpCentreMock /></Reveal>
        </div>
      </section>

      <section className="bg-white py-20 sm:py-28">
        <div className="container-x">
          <SectionHeading eyebrow="How a ticket flows" title="From first message to a clear answer" />
          <ol className="mt-14 grid gap-6 md:grid-cols-4">
            {steps.map((s, i) => (
              <Reveal key={s.title} as="li" delay={i * 60} className="relative">
                <span className="flex h-12 w-12 items-center justify-center rounded-2xl bg-ink-950 text-sm font-bold text-white">0{i + 1}</span>
                <h3 className="mt-5 text-lg font-bold text-slate-900">{s.title}</h3>
                <p className="mt-2 text-slate-600">{s.text}</p>
              </Reveal>
            ))}
          </ol>
        </div>
      </section>

      <section className="bg-slate-50 py-20 sm:py-28">
        <div className="container-x grid items-center gap-12 lg:grid-cols-2">
          <Reveal className="order-2 lg:order-1"><ReportsMock /></Reveal>
          <div className="order-1 lg:order-2">
            <SectionHeading align="left" eyebrow="Reports" title="See how your team is doing" description="Volumes, waiting times and what customers ask about most." />
          </div>
        </div>
      </section>

      <section className="bg-white py-20 sm:py-28">
        <div className="container-x">
          <SectionHeading eyebrow="Your choice" title="On its own, or with DMPVerge" />
          <div className="mt-14 grid gap-6 md:grid-cols-2">
            <Reveal className="card p-8">
              <h3 className="text-xl font-bold text-slate-900">Standalone</h3>
              <p className="mt-3 text-slate-600">For firms that only need a customer service desk. Nothing else to buy or set up.</p>
            </Reveal>
            <Reveal delay={60} className="card border-brand-200 bg-brand-50/40 p-8">
              <h3 className="text-xl font-bold text-slate-900">With DMPVerge</h3>
              <p className="mt-3 text-slate-600">Every request is linked to the client’s case, so advisers see the whole story in one place.</p>
            </Reveal>
          </div>
        </div>
      </section>

      <CtaBanner title="Want a service desk that fits your firm?" description="Tell us what you need and we will show you where DeskVerge is heading." cta="Book a demo" />
    </>
  );
}
