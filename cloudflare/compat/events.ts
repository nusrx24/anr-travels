type Handler = (event: unknown) => unknown | Promise<unknown>;

export function onDocumentCreated(
  _options: unknown,
  handler: Handler,
): {run: Handler} {
  return {run: handler};
}

export function onSchedule(
  _options: unknown,
  handler: Handler,
): {run: Handler} {
  return {run: handler};
}
