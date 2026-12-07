'use client';

import { useState, type FormEvent } from 'react';
import { ArrowRight } from 'lucide-react';
import Field from '@/components/ui/Field';
import { products } from '@/data/products';
import { CONTACT_EMAIL } from '@/data/company';

type Errors = Partial<Record<'name' | 'firm' | 'email', string>>;

export default function BookForm() {
  const [errors, setErrors] = useState<Errors>({});
  const [sent, setSent] = useState(false);

  function onSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    const name = String(f.get('name') ?? '').trim();
    const firm = String(f.get('firm') ?? '').trim();
    const email = String(f.get('email') ?? '').trim();
    const phone = String(f.get('phone') ?? '').trim();
    const message = String(f.get('message') ?? '').trim();
    const interests = f.getAll('interest').map(String);

    const next: Errors = {};
    if (!name) next.name = 'Enter your name.';
    if (!firm) next.firm = 'Enter your firm’s name.';
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) next.email = 'Enter a valid email address.';
    setErrors(next);
    if (Object.keys(next).length) return;

    const body = [
      `Name: ${name}`,
      `Firm: ${firm}`,
      `Email: ${email}`,
      phone && `Phone: ${phone}`,
      interests.length && `Interested in: ${interests.join(', ')}`,
      message && `\n${message}`,
    ]
      .filter(Boolean)
      .join('\n');

    window.location.href = `mailto:${CONTACT_EMAIL}?subject=${encodeURIComponent('Demo request')}&body=${encodeURIComponent(body)}`;
    setSent(true);
  }

  return (
    <form onSubmit={onSubmit} noValidate className="card space-y-6 p-6 sm:p-8">
      <div className="grid gap-6 sm:grid-cols-2">
        <Field id="name" label="Your name" error={errors.name}>
          <input id="name" name="name" autoComplete="name" className={`input ${errors.name ? 'input-error' : ''}`} aria-invalid={!!errors.name} aria-describedby={errors.name ? 'name-error' : undefined} />
        </Field>
        <Field id="firm" label="Firm" error={errors.firm}>
          <input id="firm" name="firm" autoComplete="organization" className={`input ${errors.firm ? 'input-error' : ''}`} aria-invalid={!!errors.firm} aria-describedby={errors.firm ? 'firm-error' : undefined} />
        </Field>
        <Field id="email" label="Work email" error={errors.email}>
          <input id="email" name="email" type="email" autoComplete="email" className={`input ${errors.email ? 'input-error' : ''}`} aria-invalid={!!errors.email} aria-describedby={errors.email ? 'email-error' : undefined} />
        </Field>
        <Field id="phone" label="Phone" optional>
          <input id="phone" name="phone" type="tel" autoComplete="tel" className="input" />
        </Field>
      </div>

      <fieldset>
        <legend className="label">What are you interested in?</legend>
        <div className="flex flex-wrap gap-3">
          {products.map((p) => (
            <label key={p.slug} className="inline-flex cursor-pointer items-center gap-2 rounded-xl border border-slate-200 px-3 py-2 text-sm text-slate-700 has-[:checked]:border-brand-500 has-[:checked]:bg-brand-50">
              <input type="checkbox" name="interest" value={p.name} className="h-4 w-4 accent-brand-600" />
              {p.name}
            </label>
          ))}
        </div>
      </fieldset>

      <Field id="message" label="Anything we should know?" optional>
        <textarea id="message" name="message" rows={4} className="input" />
      </Field>

      <div>
        <button type="submit" className="btn-primary !px-6 !py-3.5">
          Request a demo
          <ArrowRight className="h-4 w-4" />
        </button>
        <p className="mt-3 text-sm text-slate-500" role="status">
          {sent
            ? `Your email app should have opened with the request. If not, write to ${CONTACT_EMAIL}.`
            : 'This opens your email app with the request filled in.'}
        </p>
      </div>
    </form>
  );
}
