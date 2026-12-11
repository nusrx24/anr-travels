type Handler = (request: unknown) => unknown | Promise<unknown>;
type Callable = {run: Handler; __endpoint: {callableTrigger: object}};

const HTTP_STATUS: Record<string, number> = {
  "cancelled": 499,
  "unknown": 500,
  "invalid-argument": 400,
  "deadline-exceeded": 504,
  "not-found": 404,
  "already-exists": 409,
  "permission-denied": 403,
  "resource-exhausted": 429,
  "failed-precondition": 400,
  "aborted": 409,
  "out-of-range": 400,
  "unauthenticated": 401,
  "unavailable": 503,
  "data-loss": 500,
  "internal": 500,
};

const PROTOCOL_STATUS: Record<string, string> = {
  "cancelled": "CANCELLED",
  "unknown": "UNKNOWN",
  "invalid-argument": "INVALID_ARGUMENT",
  "deadline-exceeded": "DEADLINE_EXCEEDED",
  "not-found": "NOT_FOUND",
  "already-exists": "ALREADY_EXISTS",
  "permission-denied": "PERMISSION_DENIED",
  "resource-exhausted": "RESOURCE_EXHAUSTED",
  "failed-precondition": "FAILED_PRECONDITION",
  "aborted": "ABORTED",
  "out-of-range": "OUT_OF_RANGE",
  "unauthenticated": "UNAUTHENTICATED",
  "unavailable": "UNAVAILABLE",
  "data-loss": "DATA_LOSS",
  "internal": "INTERNAL",
};

export class HttpsError extends Error {
  readonly httpErrorCode: {status: number};
  readonly details?: unknown;

  constructor(readonly code: string, message: string, details?: unknown) {
    super(message);
    this.name = "HttpsError";
    this.details = details;
    this.httpErrorCode = {status: HTTP_STATUS[code] ?? 500};
  }

  toJSON(): Record<string, unknown> {
    return {
      status: PROTOCOL_STATUS[this.code] ?? "INTERNAL",
      message: this.message,
      ...(this.details === undefined ? {} : {details: this.details}),
    };
  }
}

export function onCall(
  optionsOrHandler: unknown,
  maybeHandler?: Handler,
): Callable {
  const handler = maybeHandler ?? optionsOrHandler as Handler;
  return {run: handler, __endpoint: {callableTrigger: {}}};
}

type RequestLike = {
  body?: unknown;
};

type ResponseLike = {
  statusCode?: number;
  setHeader(name: string, value: string): void;
  end(body?: string): void;
};

type ExpressResponseLike = ResponseLike & {
  set(value: string | Record<string, string>, contentType?: string):
    ExpressResponseLike;
  status(code: number): ExpressResponseLike;
  type(contentType: string): ExpressResponseLike;
  send(body: string | object): ExpressResponseLike;
  json(body: unknown): ExpressResponseLike;
};

type RequestHandler = (
  request: RequestLike,
  response: ExpressResponseLike,
) => void | Promise<void>;

function decorateResponse(response: ResponseLike): ExpressResponseLike {
  const result = response as ExpressResponseLike;
  result.set = (nameOrHeaders, value) => {
    if (typeof nameOrHeaders === "string") {
      if (value !== undefined) response.setHeader(nameOrHeaders, value);
    } else {
      for (const [name, headerValue] of Object.entries(nameOrHeaders)) {
        response.setHeader(name, headerValue);
      }
    }
    return result;
  };
  result.status = (code) => {
    response.statusCode = code;
    return result;
  };
  result.type = (contentType) => {
    response.setHeader("Content-Type", contentType === "html" ?
      "text/html; charset=utf-8" : contentType);
    return result;
  };
  result.send = (body) => {
    if (typeof body === "string") {
      response.end(body);
    } else {
      response.setHeader("Content-Type", "application/json");
      response.end(JSON.stringify(body));
    }
    return result;
  };
  result.json = (body) => {
    response.setHeader("Content-Type", "application/json");
    response.end(JSON.stringify(body));
    return result;
  };
  return result;
}

export function onRequest(
  optionsOrHandler: unknown,
  maybeHandler?: RequestHandler,
): (request: RequestLike, response: ResponseLike) => void | Promise<void> {
  const handler = (maybeHandler ?? optionsOrHandler) as RequestHandler;
  return (request, response) => handler(request, decorateResponse(response));
}
