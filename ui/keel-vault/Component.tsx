"use client";

import type { ReactNode } from "react";
import { useCallback, useEffect, useRef, useState } from "react";
import type { Address, VaultComponentProps } from "@/src/sdk";
import {
  erc20Abi,
  formatTokenAmount,
  handleTxError,
  isActionAvailableForPhase,
  readTaxVaultHostContext,
  useFlapSdk,
} from "@/src/sdk";
import { Alert, Button, Card, CardContent, CardHeader, CardTitle, DetailTile, StatusBadge, TxButton } from "@/src/ui";
import type { TxButtonState } from "@/src/ui";
import { vaultAbi } from "./VaultABI";

type ActionKey = "compound" | "add-liquidity" | "sync";

interface KeelSnapshot {
  spendable: bigint;
  commission: bigint;
  pending: bigint;
  averageCost: bigint;
  price: bigint;
  polValue: bigint;
  quoteToLp: bigint;
  lpBurned: bigint;
  paused: boolean;
  description: string;
  tokenSymbol: string;
  tokenDecimals: number;
}

function formatBnb(value?: bigint, precision = 4) {
  return formatTokenAmount(value, 18, precision);
}

export default function KeelVault(_props: VaultComponentProps) {
  const sdk = useFlapSdk();
  const { context, i18n } = sdk;
  const t = i18n.t;
  const host = readTaxVaultHostContext(context.host);

  const [snapshot, setSnapshot] = useState<KeelSnapshot | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [activeAction, setActiveAction] = useState<ActionKey | null>(null);
  const [txState, setTxState] = useState<TxButtonState>("idle");
  const resetTimerRef = useRef<number | null>(null);

  const writesAvailable = isActionAvailableForPhase("dex-listed", host.marketPhase);
  const wrongNetwork = sdk.wallet.isWrongNetwork;
  const paymentSymbol = context.paymentToken?.symbol ?? "BNB";

  const riskLevel = host.vaultInfo?.riskLevel ?? host.taxInfo?.vaultInfo?.riskLevel ?? null;
  const riskLabel =
    riskLevel === 1
      ? t("risk.low")
      : riskLevel === 2
        ? t("risk.lowMedium")
        : riskLevel === 3
          ? t("risk.medium")
          : riskLevel === 4
            ? t("risk.high")
            : riskLevel === 0
              ? t("risk.unverified")
              : t("risk.missing");
  const riskTone = riskLevel === null || riskLevel === 0 || riskLevel >= 4 ? "danger" : riskLevel >= 3 ? "warning" : "success";
  const phaseLabel =
    host.marketPhase === "dex-listed"
      ? t("badges.dexListed")
      : host.marketPhase === "internal-market"
        ? t("badges.internalMarket")
        : t("badges.phaseUnknown");

  const loadData = useCallback(async () => {
    if (!context.vaultAddress) {
      setSnapshot(null);
      return;
    }

    const [taxToken, spendable, commission, pending, averageCost, price, polValue, quoteToLp, lpBurned, paused, description] =
      await Promise.all([
        sdk.readContract<Address>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "taxToken",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "spendableQuote",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "commissionAccrued",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "pendingToken",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "averageCost",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "price",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "polValueQuote",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "quoteToLp",
        }),
        sdk.readContract<bigint>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "lpBurned",
        }),
        sdk.readContract<boolean>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "paused",
        }),
        sdk.readContract<string>({
          contract: "vault",
          address: context.vaultAddress,
          abi: vaultAbi,
          functionName: "description",
        }),
      ]);

    const [tokenSymbol, tokenDecimals] = await Promise.all([
      sdk.readContract<string>({
        contract: "token",
        address: taxToken,
        abi: erc20Abi,
        functionName: "symbol",
      }),
      sdk.readContract<number>({
        contract: "token",
        address: taxToken,
        abi: erc20Abi,
        functionName: "decimals",
      }),
    ]);

    setSnapshot({
      spendable,
      commission,
      pending,
      averageCost,
      price,
      polValue,
      quoteToLp,
      lpBurned,
      paused,
      description,
      tokenSymbol,
      tokenDecimals,
    });
  }, [context.vaultAddress, sdk]);

  useEffect(() => {
    void loadData().catch((nextError) => setError(handleTxError(nextError)));
    const timer = window.setInterval(() => {
      void loadData().catch(() => undefined);
    }, 15000);
    return () => window.clearInterval(timer);
  }, [loadData, sdk.refetchNonce]);

  useEffect(() => {
    return () => {
      if (resetTimerRef.current !== null) window.clearTimeout(resetTimerRef.current);
    };
  }, []);

  const walletError = useCallback(() => {
    if (!context.userAddress) return t("errors.connectWallet");
    if (wrongNetwork) return t("errors.switchNetwork", undefined, { requiredChain: sdk.wallet.requiredChainLabel });
    return null;
  }, [context.userAddress, sdk.wallet.requiredChainLabel, t, wrongNetwork]);

  const stageError = useCallback(() => {
    const reason = walletError();
    if (reason) return reason;
    if (!writesAvailable) return t("errors.stageUnavailable");
    return null;
  }, [t, walletError, writesAvailable]);

  const handleSwitchNetwork = useCallback(async () => {
    setError(null);
    try {
      await sdk.wallet.switchChain();
    } catch (nextError) {
      setError(
        handleTxError(nextError, {
          wrongNetwork: t("errors.switchNetwork", undefined, { requiredChain: sdk.wallet.requiredChainLabel }),
        }),
      );
    }
  }, [sdk.wallet, t]);

  const runAction = useCallback(
    async (action: ActionKey, task: () => Promise<void>) => {
      setError(null);
      setActiveAction(action);
      try {
        await task();
        setTxState("success");
        await loadData();
      } catch (nextError) {
        setTxState("failed");
        setError(
          handleTxError(nextError, {
            wrongNetwork: t("errors.switchNetwork", undefined, { requiredChain: sdk.wallet.requiredChainLabel }),
            reverted: t("errors.txFailed"),
            unknown: t("errors.txFailed"),
          }),
        );
      } finally {
        if (resetTimerRef.current !== null) window.clearTimeout(resetTimerRef.current);
        resetTimerRef.current = window.setTimeout(() => {
          resetTimerRef.current = null;
          setActiveAction(null);
          setTxState("idle");
        }, 300);
      }
    },
    [loadData, sdk.wallet.requiredChainLabel, t],
  );

  const buttonState = (action: ActionKey) => (activeAction === action ? txState : "idle");

  async function handleCompound() {
    const reason = stageError();
    if (reason) {
      setError(reason);
      return;
    }
    if (!context.vaultAddress) {
      setError(t("errors.noVault"));
      return;
    }
    await runAction("compound", async () => {
      setTxState("simulating");
      const simulation = await sdk.simulateContract({
        contract: "vault",
        address: context.vaultAddress,
        abi: vaultAbi,
        functionName: "compound",
      });
      setTxState("writing");
      const hash = await sdk.writeContract(simulation.request);
      setTxState("confirming");
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.compoundSuccess"));
    });
  }

  async function handleAddLiquidity() {
    const reason = stageError();
    if (reason) {
      setError(reason);
      return;
    }
    if (!context.vaultAddress) {
      setError(t("errors.noVault"));
      return;
    }
    await runAction("add-liquidity", async () => {
      setTxState("simulating");
      const simulation = await sdk.simulateContract({
        contract: "vault",
        address: context.vaultAddress,
        abi: vaultAbi,
        functionName: "addLiquidity",
      });
      setTxState("writing");
      const hash = await sdk.writeContract(simulation.request);
      setTxState("confirming");
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.liquiditySuccess"));
    });
  }

  async function handleSync() {
    const reason = walletError();
    if (reason) {
      setError(reason);
      return;
    }
    if (!context.vaultAddress) {
      setError(t("errors.noVault"));
      return;
    }
    await runAction("sync", async () => {
      setTxState("simulating");
      const simulation = await sdk.simulateContract({
        contract: "vault",
        address: context.vaultAddress,
        abi: vaultAbi,
        functionName: "sync",
      });
      setTxState("writing");
      const hash = await sdk.writeContract(simulation.request);
      setTxState("confirming");
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.syncSuccess"));
    });
  }

  return (
    <div className="w-full space-y-3">
      <Card>
        <CardHeader className="gap-3">
          <div className="flex flex-wrap items-center gap-2">
            <StatusBadge tone="success">{t("badges.live")}</StatusBadge>
            <StatusBadge tone={riskTone}>{riskLabel}</StatusBadge>
            <StatusBadge tone={writesAvailable ? "neutral" : "warning"}>{phaseLabel}</StatusBadge>
            {snapshot?.paused ? <StatusBadge tone="warning">{t("badges.paused")}</StatusBadge> : null}
          </div>
          <div>
            <CardTitle>{t("title")}</CardTitle>
            <p className="mt-2 text-sm leading-6 text-white/64">
              {snapshot?.description || context.host?.vaultInfo?.description || t("subtitle")}
            </p>
          </div>
        </CardHeader>
        <CardContent className="space-y-3">
          <div className="grid grid-cols-2 gap-2 md:grid-cols-4">
            <DetailTile
              label={t("overview.spendable")}
              value={`${formatBnb(snapshot?.spendable)} ${paymentSymbol}`}
              tone="primary"
            />
            <DetailTile
              label={t("overview.pending")}
              value={`${formatTokenAmount(snapshot?.pending, snapshot?.tokenDecimals ?? 18, 2)} ${snapshot?.tokenSymbol ?? context.tokenSymbol ?? ""}`}
            />
            <DetailTile label={t("overview.polValue")} value={`${formatBnb(snapshot?.polValue)} ${paymentSymbol}`} tone="success" />
            <DetailTile
              label={t("overview.riskStatus")}
              value={riskLabel}
              tone={riskTone === "success" ? "success" : "warning"}
            />
          </div>

          {riskLevel === null ? <Alert tone="danger">{t("notices.riskMissing")}</Alert> : null}
          {wrongNetwork ? (
            <Alert tone="warning">
              <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                <span>{t("errors.switchNetwork", undefined, { requiredChain: sdk.wallet.requiredChainLabel })}</span>
                <Button
                  type="button"
                  size="sm"
                  variant="secondary"
                  onClick={() => void handleSwitchNetwork()}
                  disabled={!sdk.wallet.canSwitchChain || sdk.wallet.isSwitchingChain}
                >
                  {sdk.wallet.isSwitchingChain
                    ? t("buttons.switchingNetwork")
                    : t("buttons.switchNetwork", undefined, { requiredChain: sdk.wallet.requiredChainLabel })}
                </Button>
              </div>
            </Alert>
          ) : null}
          {!writesAvailable ? <Alert tone="warning">{t("notices.listedOnly")}</Alert> : null}
          {snapshot?.paused ? <Alert tone="warning">{t("notices.paused")}</Alert> : null}
          {!context.vaultAddress ? <Alert tone="danger">{t("errors.noVault")}</Alert> : null}
          {error ? <Alert tone="danger">{error}</Alert> : null}

          <div className="space-y-2 rounded-[6px] border border-white/10 bg-black/20 p-3">
            <div className="text-sm font-semibold text-white">{t("sections.actions")}</div>
            <div className="flex flex-wrap gap-2">
              <TxButton
                idleLabel={t("actions.compound")}
                state={buttonState("compound")}
                onClick={() => void handleCompound()}
                disabled={Boolean(stageError()) || Boolean(snapshot?.paused)}
              />
              <TxButton
                idleLabel={t("actions.addLiquidity")}
                state={buttonState("add-liquidity")}
                onClick={() => void handleAddLiquidity()}
                disabled={Boolean(stageError()) || Boolean(snapshot?.paused)}
                variant="secondary"
              />
              <TxButton
                idleLabel={t("actions.sync")}
                state={buttonState("sync")}
                onClick={() => void handleSync()}
                disabled={Boolean(walletError())}
                variant="secondary"
              />
            </div>
          </div>

          <div className="grid grid-cols-2 gap-x-4 gap-y-1 text-xs text-[#84888C] md:grid-cols-4">
            <Fact label={t("overview.commission")} value={`${formatBnb(snapshot?.commission)} ${paymentSymbol}`} />
            <Fact label={t("overview.quoteToLp")} value={`${formatBnb(snapshot?.quoteToLp)} ${paymentSymbol}`} />
            <Fact label={t("overview.lpBurned")} value={formatBnb(snapshot?.lpBurned)} />
            <Fact label={t("overview.averageCost")} value={`${formatBnb(snapshot?.averageCost, 6)} ${paymentSymbol}`} />
            <Fact label={t("overview.price")} value={`${formatBnb(snapshot?.price, 6)} ${paymentSymbol}`} />
          </div>
        </CardContent>
      </Card>
    </div>
  );
}

function Fact({ label, value }: { label: string; value: ReactNode }) {
  return (
    <div className="flex min-w-0 items-center justify-between gap-2 rounded border border-white/5 px-2 py-1">
      <span className="min-w-0 truncate">{label}</span>
      <span className="shrink-0 font-medium text-white/80">{value}</span>
    </div>
  );
}
