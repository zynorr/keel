// Usage: node scripts/set-keel-testnet-binding.mjs [tokenAddress]
// Reads deployments/testnet.json (written by DeployKeelTestnet.s.sol) and rewrites the Keel UI
// manifest to a BSC testnet binding. Default proof token is Flap's public test CA.
import fs from "node:fs";
import path from "node:path";

const root = process.cwd();
const deploymentPath = path.join(root, "deployments", "testnet.json");
const manifestPath = path.join(root, "ui", "keel-vault", "manifest.json");
const PUBLIC_TEST_CA = "0xf8ac72e7adefbce6ff22d9a9238512933e247777";

if (!fs.existsSync(deploymentPath)) {
  console.error("Missing deployments/testnet.json. Run DeployKeelTestnet.s.sol first.");
  process.exit(1);
}

const deployment = JSON.parse(fs.readFileSync(deploymentPath, "utf8"));
if (Number(deployment.chainId) !== 97) {
  console.error("deployments/testnet.json is not chainId 97.");
  process.exit(1);
}

const token = (process.argv[2] || PUBLIC_TEST_CA).toLowerCase();
if (!/^0x[0-9a-f]{40}$/.test(token) || !/(7777|8888)$/.test(token)) {
  console.error("Token must be a deployed 40-hex address ending in 7777 or 8888.");
  process.exit(1);
}

const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
manifest.match = {
  bindings: [
    {
      chainId: 97,
      factoryAddress: deployment.factory,
      tokenAddresses: [token],
    },
  ],
};

fs.writeFileSync(manifestPath, `${JSON.stringify(manifest, null, 2)}\n`);
console.log(`Keel manifest bound to chain 97 factory ${deployment.factory} with token ${token}`);
