import type { ReactNode } from 'react';
import { AlertCircle } from 'lucide-react';

type Props = {
  id: string;
  label: string;
  error?: string;
  optional?: boolean;
  children: ReactNode;
};

export default function Field({ id, label, error, optional, children }: Props) {
  return (
    <div>
      <label htmlFor={id} className="label">
        {label}
        {optional && <span className="ml-1 font-normal text-slate-400">(optional)</span>}
      </label>
      {children}
      {error && (
        <p id={`${id}-error`} className="mt-2 flex items-center gap-1.5 text-sm text-red-600" role="alert">
          <AlertCircle className="h-4 w-4" />
          {error}
        </p>
      )}
    </div>
  );
}
