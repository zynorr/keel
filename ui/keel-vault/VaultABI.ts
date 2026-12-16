import { parseAbi } from "viem";

export const vaultAbi = parseAbi([
  "function taxToken() view returns (address)",
  "function factory() view returns (address)",
  "function vaultQuoteToken() view returns (address)",
  "function spendableQuote() view returns (uint256)",
  "function commissionAccrued() view returns (uint256)",
  "function pendingToken() view returns (uint256)",
  "function averageCost() view returns (uint256)",
  "function price() view returns (uint256)",
  "function polValueQuote() view returns (uint256)",
  "function quoteToLp() view returns (uint256)",
  "function lpBurned() view returns (uint256)",
  "function paused() view returns (bool)",
  "function description() view returns (string)",
  "function compound()",
  "function addLiquidity()",
  "function sync()",
  "function syncCommission()",
]);
