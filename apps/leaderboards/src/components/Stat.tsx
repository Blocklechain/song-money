export function StatRow({ children }: { children: React.ReactNode }) {
  return <div className="stats">{children}</div>;
}

export function Stat({ value, label }: { value: React.ReactNode; label: string }) {
  return (
    <div className="stat">
      <div className="stat__value">{value}</div>
      <div className="stat__label">{label}</div>
    </div>
  );
}
