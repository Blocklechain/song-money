"use client";

import { useEffect, useState } from "react";
import {
  StoreCatalogResponse,
  WalletResponse,
  type StoreProduct,
  type WalletResponse as WalletResponseT,
} from "@songmoney/contracts";
import { Card, CardBody, CardHeader } from "@/components/ui";
import { useApi } from "@/lib/session";

/**
 * Publish-token balance + the IAP purchase SEAM (SPEC §10). Balances are
 * SERVER-authoritative (free vs purchased shown separately). Purchases are
 * Apple IAP only and are device-gated — they complete in the iOS app via
 * StoreKit, never here. This panel surfaces the balance and the product
 * catalog honestly; it NEVER fabricates a purchase or a balance change.
 */
export function WalletPanel() {
  const api = useApi();
  const [wallet, setWallet] = useState<WalletResponseT | null>(null);
  const [products, setProducts] = useState<StoreProduct[]>([]);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const [w, cat] = await Promise.all([
          api.request("/wallet", { method: "GET", schema: WalletResponse }),
          api.request("/iap/products", { method: "GET", schema: StoreCatalogResponse, token: null }),
        ]);
        if (cancelled) return;
        setWallet(w);
        setProducts(cat.products.filter((p) => p.active && p.kind === "upload"));
      } catch (err) {
        if (!cancelled) setError(err instanceof Error ? err.message : "Could not load your wallet.");
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [api]);

  return (
    <Card>
      <CardHeader
        title="Upload tokens"
        subtitle="One token is spent when a song is published (SPEC §10)."
      />
      <CardBody>
        {error && (
          <p className="field__error" role="alert">
            {error}
          </p>
        )}
        {wallet ? (
          <div className="wallet">
            <div className="wallet__total" aria-live="polite">
              <span className="wallet__num">{wallet.upload.total}</span>
              <span className="wallet__unit">tokens available</span>
            </div>
            <p className="wallet__split">
              {wallet.upload.free_balance} free · {wallet.upload.purchased_balance} purchased
            </p>
          </div>
        ) : (
          !error && <p className="lede">Loading balance…</p>
        )}

        <div className="wallet__store">
          <p className="wallet__store-head">Need more? Buy in the song.money iOS app:</p>
          <ul className="wallet__products">
            {products.map((p) => (
              <li key={p.sku} className="wallet__product">
                <span>{p.title}</span>
                <span className="money">{p.price_display}</span>
              </li>
            ))}
          </ul>
          <p className="wallet__note">
            Purchases are Apple In-App Purchases and complete in the mobile app. Balances update
            here after the server verifies the receipt — this page never grants tokens.
          </p>
        </div>
      </CardBody>
    </Card>
  );
}
