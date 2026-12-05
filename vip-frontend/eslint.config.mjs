import { dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { FlatCompat } from "@eslint/eslintrc";

// ESLint 9 flat config; same rules as the former .eslintrc.json.
const compat = new FlatCompat({ baseDirectory: dirname(fileURLToPath(import.meta.url)) });

const config = [
  { ignores: ["node_modules/**", ".next/**", "out/**", "file-manager-package/**", "file-manager-release-*/**", "*.zip", "next-env.d.ts"] },
  ...compat.extends("next/core-web-vitals", "next/typescript"),
  // ESLint 9 also lints .cjs; CommonJS require() is correct there.
  { files: ["**/*.cjs"], rules: { "@typescript-eslint/no-require-imports": "off" } },
];

export default config;
