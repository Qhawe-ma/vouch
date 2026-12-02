import type { PricePoint } from "@/lib/data";
import { formatClock, formatUsdText, hypeToUsd } from "@/lib/format";

export function PriceChart({ points }: { points: PricePoint[] }) {
  const width = 600;
  const height = 180;
  const prices = points.map((point) => point.price);
  const min = Math.min(...prices);
  const max = Math.max(...prices);
  const span = max - min || max || 1;
  const coords = points.map((point, index) => {
    const x = (index / Math.max(points.length - 1, 1)) * width;
    const y = 16 + (1 - (point.price - min) / span) * (height - 40);
    return { x, y };
  });
  const line = coords.map((point, index) => `${index === 0 ? "M" : "L"}${point.x.toFixed(1)} ${point.y.toFixed(1)}`).join(" ");
  const area = `${line} L${width} ${height - 4} L0 ${height - 4} Z`;
  const last = coords[coords.length - 1];
  const firstPoint = points[0];
  const lastPoint = points[points.length - 1];

  return (
    <section className="flex flex-col gap-3 rounded-xl bg-surface-container p-4 shadow-sm lg:gap-space-md lg:p-space-lg">
      <div className="flex items-center justify-between gap-3">
        <div className="flex items-center gap-space-sm">
          <span className="font-label-xs text-label-xs uppercase text-outline">Price</span>
          <span className="hidden font-mono-sm text-mono-sm text-on-surface-variant sm:inline">
            {min === max ? formatUsdText(hypeToUsd(min)) : `${formatUsdText(hypeToUsd(min))} – ${formatUsdText(hypeToUsd(max))}`}
          </span>
        </div>
        <span className="font-body-sm text-body-sm text-outline">Sample series, not a trade history</span>
      </div>
      <div className="relative h-36 w-full overflow-hidden rounded-xl bg-surface-container-low p-2 lg:h-56 lg:p-4">
        <svg viewBox={`0 0 ${width} ${height}`} preserveAspectRatio="none" className="h-full w-full overflow-visible text-primary" role="img" aria-label="Sample price series">
          <defs>
            <linearGradient id="priceAreaGrad" x1="0" x2="0" y1="0" y2="1">
              <stop offset="0%" stopColor="currentColor" stopOpacity="0.28" />
              <stop offset="100%" stopColor="currentColor" stopOpacity="0" />
            </linearGradient>
          </defs>
          {[30, 80, 130].map((y) => (
            <line key={y} x1="0" x2={width} y1={y} y2={y} stroke="currentColor" strokeOpacity="0.08" strokeDasharray="4 4" />
          ))}
          <path d={area} fill="url(#priceAreaGrad)" />
          <path d={line} fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinejoin="round" strokeLinecap="round" />
          {last && (
            <>
              <circle cx={last.x} cy={last.y} r="9" fill="currentColor" fillOpacity="0.2" />
              <circle cx={last.x} cy={last.y} r="4.5" fill="currentColor" />
            </>
          )}
        </svg>
      </div>
      <div className="flex items-center justify-between font-mono-sm text-mono-sm text-outline">
        <span>{firstPoint ? formatClock(firstPoint.t) : ""}</span>
        <span className="sm:hidden">
          {min === max ? formatUsdText(hypeToUsd(min)) : `${formatUsdText(hypeToUsd(min))} – ${formatUsdText(hypeToUsd(max))}`}
        </span>
        <span>{lastPoint ? formatClock(lastPoint.t) : ""}</span>
      </div>
    </section>
  );
}
