import { useEffect, useState } from "react";

type Health = {
  status: string;
  db: string;
  extraction_mode: string;
};

const apiBase = import.meta.env.VITE_API_BASE_URL ?? "http://localhost:8000";

export function App() {
  const [health, setHealth] = useState<Health | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    fetch(`${apiBase}/health`)
      .then(async (response) => {
        const body = (await response.json()) as Health;
        if (!cancelled) {
          setHealth(body);
        }
      })
      .catch(() => {
        if (!cancelled) {
          setError("API unreachable");
        }
      });
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <main style={{ fontFamily: "sans-serif", margin: "2rem" }}>
      <h1>MemoryMesh</h1>
      <p>Hello-world deploy check. The decision engine is not in this build.</p>
      {error && <p>{error}</p>}
      {!error && !health && <p>Checking API…</p>}
      {health && (
        <ul>
          <li>status: {health.status}</li>
          <li>db: {health.db}</li>
          <li>extraction mode: {health.extraction_mode}</li>
        </ul>
      )}
    </main>
  );
}
