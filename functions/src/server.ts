// The same callable functions run behind this HTTP adapter locally and in
// the Cloudflare Worker. The app calls POST <SERVER_URL>/<name> with the
// Firebase callable protocol (body {data}; the signed-in staff member's
// Firebase ID token in Authorization), so every check inside the
// functions (sign-in, permissions, transactions, daily limits) is the same.
// Text messages go out after each action and on the Worker's scheduled sweep.
import {createServer, IncomingMessage, Server, ServerResponse}
  from "node:http";
import {timingSafeEqual} from "node:crypto";
import {getAuth} from "firebase-admin/auth";
import {logger} from "firebase-functions/v2";
import {HttpsError} from "firebase-functions/v2/https";
import * as functions from "./index";

const MAX_BODY = 2 * 1024 * 1024;
const LONG_TYPES = ["type.googleapis.com/google.protobuf.Int64Value",
  "type.googleapis.com/google.protobuf.UInt64Value"];

type Runnable = {run: (request: unknown) => unknown;
  __endpoint?: {callableTrigger?: unknown}};
type CustomerPageHandler = (
  request: IncomingMessage & {body?: unknown},
  response: ServerResponse,
) => void | Promise<void>;
const exported = functions as unknown as Record<string, Runnable>;

/** The app's server actions by name (never the triggers or the page). */
export const callables = new Map(Object.entries(exported)
  .filter(([, f]) => !!f?.__endpoint?.callableTrigger));

/**
 * The callable protocol's JSON form of a result (as firebase-functions).
 * @param {unknown} data Value.
 * @return {unknown} JSON value.
 */
function encode(data: unknown): unknown {
  if (data === null || data === undefined) return null;
  if (data instanceof Number) data = data.valueOf();
  if (typeof data === "number") {
    if (Number.isFinite(data)) return data;
    throw new Error("Data cannot be encoded in JSON.");
  }
  if (typeof data === "boolean" || typeof data === "string") return data;
  if (Array.isArray(data)) return data.map(encode);
  return Object.fromEntries(Object.entries(data as object)
    .map(([k, v]) => [k, encode(v)]));
}

/**
 * Request data from the callable protocol's JSON form.
 * @param {unknown} data JSON value.
 * @return {unknown} Value.
 */
function decode(data: unknown): unknown {
  if (data === null || typeof data !== "object") return data;
  const typed = (data as Record<string, unknown>)["@type"];
  if (typeof typed === "string") {
    const value = parseFloat(String((data as {value?: unknown}).value));
    if (!LONG_TYPES.includes(typed) || isNaN(value)) {
      throw new HttpsError("invalid-argument", "Bad Request");
    }
    return value;
  }
  if (Array.isArray(data)) return data.map(decode);
  return Object.fromEntries(Object.entries(data).map(([k, v]) =>
    [k, decode(v)]));
}

/**
 * Write a JSON answer.
 * @param {ServerResponse} res Response.
 * @param {number} status HTTP status.
 * @param {Object} body Body.
 */
function send(res: ServerResponse, status: number, body: unknown): void {
  res.writeHead(status, {"Content-Type": "application/json",
    "Cache-Control": "no-store"});
  res.end(JSON.stringify(body));
}

/**
 * The request body (JSON), at most MAX_BODY bytes.
 * @param {IncomingMessage} req Request.
 * @return {Promise<unknown>} Parsed body.
 */
async function readJson(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > MAX_BODY) throw new HttpsError("invalid-argument", "Too large");
    chunks.push(chunk as Buffer);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new HttpsError("invalid-argument", "Bad Request");
  }
}

/**
 * Compare a presented secret with the expected one in constant time.
 * @param {string} given Presented.
 * @param {string} expected Expected (at least 24 characters).
 * @return {boolean} Equal.
 */
function sameSecret(given: string, expected: string): boolean {
  const a = Buffer.from(given);
  const b = Buffer.from(expected);
  return expected.length >= 24 && a.length === b.length &&
    timingSafeEqual(a, b);
}

let sweeping: Promise<void> | null = null;
let sweepAgain = false;

/**
 * Send due text messages now (one sweep at a time; another one follows if
 * more arrived meanwhile). Never throws.
 * @return {Promise<void>} When this round is done.
 */
export function sweepSoon(): Promise<void> {
  if (sweeping) {
    sweepAgain = true;
    return sweeping;
  }
  sweeping = (async () => {
    do {
      sweepAgain = false;
      await exported.sweepMessageQueue.run({});
    } while (sweepAgain);
  })().catch((e) => {
    logger.error("Message sweep failed", {error: String(e)});
  }).finally(() => {
    sweeping = null;
  });
  return sweeping;
}

/**
 * The web server.
 * @param {Object} options Allowed browser origins (the web app's address)
 *   and the timer's secret.
 * @return {Server} Not yet listening.
 */
export function appServer(options: {
  origins: string[];
  sweepToken: string;
  onBackground?: (task: Promise<unknown>) => void;
}): Server {
  return createServer(async (req, res) => {
    const origin = String(req.headers.origin ?? "");
    const allowed = origin !== "" && options.origins.includes(origin);
    if (allowed) {
      res.setHeader("Access-Control-Allow-Origin", origin);
      res.setHeader("Vary", "Origin");
      res.setHeader("Access-Control-Allow-Methods", "POST, OPTIONS");
      res.setHeader("Access-Control-Allow-Headers", String(
        req.headers["access-control-request-headers"] ??
          "Authorization, Content-Type"));
      res.setHeader("Access-Control-Max-Age", "3600");
    }
    const path = (req.url ?? "/").split("?")[0];
    if (req.method === "OPTIONS") {
      res.writeHead(allowed ? 204 : 403).end();
      return;
    }
    if (req.method === "GET" && path === "/health") {
      res.writeHead(200, {"Content-Type": "text/plain"}).end("ok");
      return;
    }
    if (path === "/t" || path.startsWith("/t/")) {
      if (req.method === "POST") {
        try {
          (req as IncomingMessage & {body?: unknown}).body =
            await readJson(req);
        } catch {
          send(res, 400, {error: {status: "INVALID_ARGUMENT",
            message: "Bad Request"}});
          return;
        }
      }
      const customerPage = exported.customerPage as unknown as
        CustomerPageHandler;
      await customerPage(req, res);
      return;
    }
    if (req.method !== "POST") {
      res.writeHead(405, {"Allow": "POST"}).end();
      return;
    }
    if (path === "/sweep") {
      if (!sameSecret(String(req.headers["x-sweep-token"] ?? ""),
        options.sweepToken)) {
        res.writeHead(403).end();
        return;
      }
      await sweepSoon();
      send(res, 200, {result: "ok"});
      return;
    }
    const fn = callables.get(path.slice(1));
    if (!fn) {
      send(res, 404, {error: {status: "NOT_FOUND", message: "Not found"}});
      return;
    }
    try {
      const header = String(req.headers.authorization ?? "");
      let auth: {uid: string; token: unknown} | undefined;
      if (header.startsWith("Bearer ")) {
        try {
          const token = await getAuth().verifyIdToken(header.slice(7));
          auth = {uid: token.uid, token};
        } catch {
          throw new HttpsError("unauthenticated", "Unauthenticated");
        }
      }
      const body = await readJson(req);
      if (typeof body !== "object" || body === null || !("data" in body)) {
        throw new HttpsError("invalid-argument", "Bad Request");
      }
      const result = await fn.run({data: decode(body.data), auth,
        rawRequest: req, acceptsStreaming: false});
      send(res, 200, {result: encode(result)});
      // What the Firestore trigger did: send the new message (if any).
      const sweep = sweepSoon();
      options.onBackground?.(sweep);
    } catch (e) {
      if (e instanceof HttpsError) {
        send(res, e.httpErrorCode.status, {error: e.toJSON()});
      } else {
        logger.error("Server action failed", {action: path.slice(1),
          error: String(e)});
        send(res, 500, {error: {status: "INTERNAL", message: "INTERNAL"}});
      }
    }
  });
}

if (typeof module !== "undefined" && require.main === module) {
  const port = Number(process.env.PORT ?? 8080);
  appServer({
    origins: (process.env.ALLOWED_ORIGINS ?? "").split(",")
      .map((s) => s.trim()).filter((s) => s),
    sweepToken: process.env.SWEEP_TOKEN ?? "",
  }).listen(port, () => logger.info("ANR server listening", {port,
    actions: callables.size}));
}
