#!/usr/bin/env node
/**
 * Capture headless Chromium screenshots of Argo CD, Grafana, or Prometheus via port-forward.
 * Reads Argo CD admin password from ARGOCD_PW_FILE (default $HOME/.cache/adp-demo/argocd-pw)
 * or ARGOCD_PASSWORD env var. Never logs credentials.
 */
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const cacheDir = path.join(os.homedir(), ".cache");
const pwPath =
  process.env.PW_MODULE_PATH || path.join(cacheDir, "adp-demo/pw/node_modules/playwright");
const { chromium } = require(pwPath);

const mode = process.argv[2];
const outPath = process.argv[3];
const customUrl = process.argv[4];

if (!mode || !outPath) {
  console.error("Usage: capture-ui.mjs <argocd|grafana|prometheus> <out.png> [url]");
  process.exit(2);
}

const chromePath =
  process.env.CHROME_PATH ||
  path.join(cacheDir, "ms-playwright/chromium-1255/chrome-linux64/chrome");

async function main() {
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  const browser = await chromium.launch({
    executablePath: fs.existsSync(chromePath) ? chromePath : undefined,
    headless: true,
    args: ["--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage"],
  });

  try {
    const viewport =
      mode === "argocd"
        ? { width: 1350, height: 900 }
        : { width: 1440, height: 960 };
    const context = await browser.newContext({
      viewport,
      ignoreHTTPSErrors: true,
      deviceScaleFactor: 1,
    });
    const page = await context.newPage();

    if (mode === "argocd") {
      const baseUrl = customUrl || "https://127.0.0.1:8443";
      const pwFile = process.env.ARGOCD_PW_FILE || path.join(cacheDir, "adp-demo/argocd-pw");
      const password =
        process.env.ARGOCD_PASSWORD ||
        fs.readFileSync(pwFile, "utf8").trim();

      await page.goto(`${baseUrl}/login`, {
        waitUntil: "networkidle",
        timeout: 30000,
      });

      const passInput = page.locator('input[type="password"]').first();
      if (await passInput.isVisible({ timeout: 5000 }).catch(() => false)) {
        const userInput = page.locator('input:not([type="password"])').first();
        await userInput.fill("admin");
        await passInput.fill(password);
        await page.locator('button[type="submit"], button:has-text("Sign In")').first().click();
        await page.waitForURL((u) => !u.pathname.includes("/login"), {
          timeout: 20000,
        });
      }

      await page.goto(`${baseUrl}/applications/argocd/delivery-api`, {
        waitUntil: "networkidle",
        timeout: 30000,
      });
      await page.waitForFunction(
        () => document.body && document.body.innerText.includes("delivery-api"),
        null,
        { timeout: 20000 }
      );
      await page.waitForTimeout(3000);
      await page.screenshot({ path: outPath, fullPage: false });
    } else if (mode === "grafana") {
      const url =
        customUrl ||
        "http://127.0.0.1:3000/d/delivery-api-slo/delivery-api-slo?orgId=1&kiosk&from=now-15m&to=now";
      await page.goto(url, { waitUntil: "networkidle", timeout: 30000 });
      await page.waitForSelector('.panel-container, [data-testid*="Panel header"]', {
        timeout: 20000,
      }).catch(() => {});
      await page.waitForTimeout(5000);
      await page.screenshot({ path: outPath, fullPage: false });
    } else if (mode === "prometheus") {
      const url = customUrl || "http://127.0.0.1:9090/alerts";
      await page.goto(url, { waitUntil: "networkidle", timeout: 30000 });
      await page.waitForTimeout(2000);
      const alertBtns = page.locator(".alert_header, button.btn-link");
      const count = await alertBtns.count();
      for (let i = 0; i < count; i++) {
        await alertBtns.nth(i).click().catch(() => {});
      }
      await page.waitForTimeout(1000);
      await page.screenshot({ path: outPath, fullPage: false });
    } else {
      throw new Error(`Unknown mode: ${mode}`);
    }

    console.log(`Saved ${mode} screenshot -> ${outPath}`);
  } finally {
    await browser.close();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
