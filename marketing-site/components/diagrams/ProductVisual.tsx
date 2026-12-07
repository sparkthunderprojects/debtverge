import type { Product } from '@/data/products';
import { icons } from '@/components/ui/Icon';
import { DiagramFrame, Flow, Node, W, H } from '@/components/diagrams/primitives';

export default function ProductVisual({ product }: { product: Product }) {
  const n = product.flow.length;
  const nodeH = 40;
  const gap = n === 4 ? 14 : 24;
  const total = n * nodeH + (n - 1) * gap;
  const top = (H - total) / 2;
  const nodeW = 190;
  const x = (W - nodeW) / 2;
  const active = Math.min(1, n - 1);

  return (
    <DiagramFrame label={`${product.name}: ${product.flow.map((f) => f.label).join(', then ')}`}>
      {({ grad, glow }) => (
        <>
          <circle cx={W / 2} cy={H / 2} r={100} fill={`url(#${glow})`} />
          {product.flow.slice(0, -1).map((_, i) => {
            const y1 = top + i * (nodeH + gap) + nodeH;
            const y2 = y1 + gap;
            return <Flow key={i} d={`M${W / 2} ${y1} L${W / 2} ${y2}`} grad={grad} />;
          })}
          {product.flow.map((f, i) => (
            <Node
              key={f.label}
              x={x}
              y={top + i * (nodeH + gap)}
              w={nodeW}
              icon={icons[f.icon]}
              label={f.label}
              sub={f.sub}
              active={i === active}
              grad={grad}
            />
          ))}
        </>
      )}
    </DiagramFrame>
  );
}
