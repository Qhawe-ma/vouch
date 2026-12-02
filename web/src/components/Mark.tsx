export function Mark({ className = "h-6 w-6" }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" className={className} aria-hidden="true">
      <rect width="24" height="24" rx="6" fill="#192d31" />
      <rect x="5" y="13" width="3" height="6" fill="#7cd7c2" />
      <rect x="10.5" y="9" width="3" height="10" fill="#65c0da" />
      <rect x="16" y="5" width="3" height="14" fill="#d1e6ec" />
    </svg>
  );
}

const PALETTE = ["#82dcf7", "#65c0da", "#7cd7c2", "#bec8cc", "#9ef9e3"];

function hash(seed: string): number {
  let h = 2166136261;
  for (let i = 0; i < seed.length; i++) {
    h ^= seed.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

export function CoinMark({ seed, size = 36 }: { seed: string; size?: number }) {
  const h = hash(seed);
  const ink = PALETTE[h % PALETTE.length];
  const wash = PALETTE[(h >> 3) % PALETTE.length];
  const kind = h % 4;
  return (
    <svg width={size} height={size} viewBox="0 0 36 36" aria-hidden="true" className="shrink-0">
      <rect width="36" height="36" rx="8" fill="#24383c" />
      {kind === 0 && (
        <>
          <rect x="7" y="18" width="5" height="11" fill={ink} />
          <rect x="15" y="11" width="5" height="18" fill={wash} />
          <rect x="23" y="15" width="5" height="14" fill={ink} />
        </>
      )}
      {kind === 1 && (
        <>
          <circle cx="18" cy="18" r="10" fill="none" stroke={ink} strokeWidth="2.4" />
          <circle cx="18" cy="18" r="4" fill={wash} />
        </>
      )}
      {kind === 2 && (
        <>
          <path d="M6 26 L18 8 L30 26 Z" fill="none" stroke={ink} strokeWidth="2" />
          <path d="M12 26 L18 16 L24 26" fill={wash} />
        </>
      )}
      {kind === 3 && (
        <>
          <rect x="6" y="6" width="14" height="14" fill={ink} />
          <rect x="16" y="16" width="14" height="14" fill={wash} />
        </>
      )}
    </svg>
  );
}
