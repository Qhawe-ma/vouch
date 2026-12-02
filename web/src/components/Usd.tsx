import { formatUsd, hypeToUsd } from "@/lib/format";

export function Usd({
  hype,
  className,
}: {
  hype: number;
  className?: string;
}) {
  const formatted = formatUsd(hypeToUsd(hype));
  if (formatted.kind === "plain") return <span className={className}>{formatted.text}</span>;
  return (
    <span className={className}>
      $0.0<sub className="text-[0.65em]">{formatted.zeros}</sub>
      {formatted.digits}
    </span>
  );
}
