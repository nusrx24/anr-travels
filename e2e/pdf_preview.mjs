// Renders page 1 of a PDF with pdf.js in the browser, so the ACTUAL PDF can
// be inspected as an image, in colour and in grayscale (black-and-white
// printing). Local only: a tiny server on 127.0.0.1.
import http from "node:http";
import {readFile} from "node:fs/promises";
import {join, dirname, basename} from "node:path";
import {fileURLToPath} from "node:url";

const pdfjsRoot = join(dirname(fileURLToPath(import.meta.url)),
  "node_modules", "pdfjs-dist", "build");

const viewer = (file) => `<!doctype html><meta charset="utf-8">
<body style="margin:0;background:#888">
<canvas id="c" style="display:block;margin:10px auto;background:#fff"></canvas>
<script type="module">
import * as pdfjs from "/pdfjs/pdf.min.mjs";
pdfjs.GlobalWorkerOptions.workerSrc = "/pdfjs/pdf.worker.min.mjs";
const doc = await pdfjs.getDocument({url: "/file/${file}"}).promise;
const page = await doc.getPage(1);
const viewport = page.getViewport({scale: 1.6});
const canvas = document.getElementById("c");
canvas.width = viewport.width; canvas.height = viewport.height;
await page.render({canvasContext: canvas.getContext("2d"), viewport}).promise;
window.pdfInfo = {pages: doc.numPages};
</script></body>`;

/**
 * Save colour and grayscale images of page 1 of [pdfPath].
 * @param {Object} browser Playwright browser.
 * @param {string} pdfPath PDF file.
 * @param {string} outBase Output path without ".png".
 * @return {Promise<number>} Number of pages in the PDF.
 */
export async function renderPdf(browser, pdfPath, outBase) {
  const server = http.createServer(async (req, res) => {
    const path = decodeURIComponent(req.url.split("?")[0]);
    try {
      if (path === "/view") {
        return res.writeHead(200, {"Content-Type": "text/html"})
          .end(viewer(encodeURIComponent(basename(pdfPath))));
      }
      if (path.startsWith("/pdfjs/")) {
        return res.writeHead(200, {"Content-Type": "text/javascript"})
          .end(await readFile(join(pdfjsRoot, basename(path))));
      }
      if (path.startsWith("/file/")) {
        return res.writeHead(200, {"Content-Type": "application/pdf"})
          .end(await readFile(pdfPath));
      }
    } catch {
      // fall through
    }
    res.writeHead(404).end();
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const page = await browser.newPage({viewport: {width: 760, height: 1100}});
  try {
    await page.goto(`http://127.0.0.1:${server.address().port}/view`);
    await page.waitForFunction(() => window.pdfInfo, null, {timeout: 30000});
    const {pages} = await page.evaluate(() => window.pdfInfo);
    await page.locator("#c").screenshot({path: outBase + ".png"});
    await page.evaluate(() => {
      document.getElementById("c").style.filter = "grayscale(1)";
    });
    await page.locator("#c").screenshot({path: outBase + "-bw.png"});
    return pages;
  } finally {
    await page.close();
    server.close();
  }
}
