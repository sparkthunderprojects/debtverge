import { useId, type ReactNode } from 'react';
import type { LucideIcon } from 'lucide-react';

export const W = 400;
export const H = 250;

export function DiagramFrame({
  children,
  label,
}: {
  children: (ids: { grad: string; glow: string }) => ReactNode;
  label: string;
}) {
  const uid = useId().replace(/[^a-zA-Z0-9]/g, '');
  const grid = `grid-${uid}`;
  const grad = `grad-${uid}`;
  const glow = `glow-${uid}`;
  return (
    <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="xMidYMid slice" className="block h-full w-full" role="img" aria-label={label}>
      <defs>
        <pattern id={grid} width="20" height="20" patternUnits="userSpaceOnUse">
          <path d="M20 0H0V20" fill="none" stroke="rgba(148,163,184,0.08)" strokeWidth="1" />
        </pattern>
        <linearGradient id={grad} x1="0" y1="0" x2="1" y2="1">
          <stop offset="0%" stopColor="#2563EB" />
          <stop offset="100%" stopColor="#22D3EE" />
        </linearGradient>
        <radialGradient id={glow} cx="50%" cy="50%" r="50%">
          <stop offset="0%" stopColor="#22D3EE" stopOpacity="0.35" />
          <stop offset="100%" stopColor="#22D3EE" stopOpacity="0" />
        </radialGradient>
      </defs>
      <rect width={W} height={H} fill="#060816" />
      <rect width={W} height={H} fill={`url(#${grid})`} />
      {children({ grad, glow })}
    </svg>
  );
}

type NodeProps = {
  x: number;
  y: number;
  w?: number;
  h?: number;
  icon: LucideIcon;
  label: string;
  sub?: string;
  active?: boolean;
  grad?: string;
};

export function Node({ x, y, w = 96, h = 40, icon: Icon, label, sub, active, grad }: NodeProps) {
  return (
    <g>
      <rect
        x={x}
        y={y}
        width={w}
        height={h}
        rx={10}
        fill={active ? '#0F1A3D' : '#0B1024'}
        stroke={active && grad ? `url(#${grad})` : 'rgba(148,163,184,0.22)'}
        strokeWidth={active ? 1.5 : 1}
      />
      <rect x={x + 8} y={y + h / 2 - 11} width={22} height={22} rx={6} fill={active ? '#2563EB' : '#1C2648'} />
      <Icon x={x + 12} y={y + h / 2 - 7} width={14} height={14} color={active ? '#fff' : '#67E8F9'} strokeWidth={2} />
      <text x={x + 38} y={sub ? y + h / 2 - 2 : y + h / 2 + 4} fill="#E2E8F0" fontSize="11" fontWeight="500" fontFamily="Inter, sans-serif">
        {label}
      </text>
      {sub && (
        <text x={x + 38} y={y + h / 2 + 11} fill="#64748B" fontSize="9" fontFamily="Inter, sans-serif">
          {sub}
        </text>
      )}
    </g>
  );
}

export function Flow({ d, grad, animated = true }: { d: string; grad: string; animated?: boolean }) {
  return (
    <g>
      <path d={d} fill="none" stroke="rgba(148,163,184,0.18)" strokeWidth={1.5} />
      <path
        d={d}
        fill="none"
        stroke={`url(#${grad})`}
        strokeWidth={1.5}
        strokeDasharray="4 8"
        strokeLinecap="round"
        className={animated ? 'animate-dash' : ''}
      />
    </g>
  );
}
