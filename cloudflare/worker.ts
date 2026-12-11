import {env as processEnv} from "node:process";
import {httpServerHandler} from "cloudflare:node";

interface Env {
  ASSETS: {fetch(request: Request): Promise<Response>};
  APP_ENV: string;
  APP_WEB_URL: string;
  SERVER_URL: string;
  GCLOUD_PROJECT: string;
  ALLOWED_ORIGINS: string;
  CUSTOMER_LINK_BASE_URL: string;
  GOOGLE_SERVICE_ACCOUNT_JSON?: string;
  SWEEP_TOKEN?: string;
  NOTIFYLK_USER_ID?: string;
  NOTIFYLK_API_KEY?: string;
  SMS_TEST_RECIPIENTS?: string;
  TINYURL_API_TOKEN?: string;
  SMS_MODE?: string;
  SMS_DAILY_LIMIT?: string;
  SMS_TEST_DAILY_LIMIT?: string;
  SMS_SENDER_ID?: string;
  SHORT_LINKS?: string;
  SMS_SHOW_EARLIER_PAYMENTS?: string;
  [key: string]: unknown;
}

interface FunctionModule {
  sweepMessageQueue: {run(event: unknown): unknown | Promise<unknown>};
}

interface Runtime {
  fetch(
    request: Request,
    env: Env,
    context: ExecutionContext,
  ): Response | Promise<Response>;
  functions: FunctionModule;
}

let runtimePromise: Promise<Runtime> | undefined;
const activeContexts = new Set<ExecutionContext>();

function setRuntimeEnv(env: Env): void {
  for (const [key, value] of Object.entries(env)) {
    if (typeof value === "string") {
      processEnv[key] = value;
    }
  }
}

async function createRuntime(env: Env): Promise<Runtime> {
  if (!env.GOOGLE_SERVICE_ACCOUNT_JSON) {
    throw new Error("Missing Worker secret GOOGLE_SERVICE_ACCOUNT_JSON.");
  }

  setRuntimeEnv(env);
  const firestoreApp = await import("@ljoukov/firebase-admin-cloudflare/app");
  if (firestoreApp.getApps().length === 0) {
    firestoreApp.initializeApp({
      serviceAccountJson: env.GOOGLE_SERVICE_ACCOUNT_JSON,
    });
  }

  const serverModule = await import("../functions/src/server");
  const functions = await import("../functions/src/index");
  const nodeServer = serverModule.appServer({
    origins: env.ALLOWED_ORIGINS.split(",").map((origin) => origin.trim())
      .filter(Boolean),
    sweepToken: env.SWEEP_TOKEN ?? "",
    onBackground: (task) => {
      for (const ctx of activeContexts) {
        ctx.waitUntil(task);
        return;
      }
    },
  });
  const httpHandler = httpServerHandler(nodeServer as never);
  if (!httpHandler.fetch) {
    throw new Error("Cloudflare HTTP server handler has no fetch handler.");
  }
  return {
    fetch: (request, requestEnv, context) =>
      httpHandler.fetch!(request, requestEnv, context),
    functions: functions as unknown as FunctionModule,
  };
}

async function getRuntime(env: Env): Promise<Runtime> {
  setRuntimeEnv(env);
  if (!runtimePromise) {
    runtimePromise = createRuntime(env);
    runtimePromise.catch(() => {
      runtimePromise = undefined;
    });
  }
  return runtimePromise;
}

function isCustomerLinkPath(pathname: string): boolean {
  return pathname === "/t" || pathname.startsWith("/t/");
}

export default {
  async fetch(
    request: Request,
    env: Env,
    context: ExecutionContext,
  ): Promise<Response> {
    const {pathname} = new URL(request.url);
    if (request.method === "GET" && pathname === "/health") {
      return new Response("ok", {headers: {"Content-Type": "text/plain"}});
    }

    const isApiRequest = request.method === "POST" ||
      request.method === "OPTIONS" || isCustomerLinkPath(pathname);
    if (!isApiRequest) return env.ASSETS.fetch(request);

    activeContexts.add(context);
    try {
      return await (await getRuntime(env)).fetch(request, env, context);
    } catch (error) {
      console.error("Worker API initialization failed", error);
      return Response.json({
        error: {status: "UNAVAILABLE", message: "Backend unavailable."},
      }, {status: 503, headers: {"Cache-Control": "no-store"}});
    } finally {
      activeContexts.delete(context);
    }
  },

  async scheduled(
    _controller: unknown,
    env: Env,
    context: ExecutionContext,
  ): Promise<void> {
    const runtime = await getRuntime(env);
    context.waitUntil(Promise.resolve(
      runtime.functions.sweepMessageQueue.run({}),
    ));
  },
};
