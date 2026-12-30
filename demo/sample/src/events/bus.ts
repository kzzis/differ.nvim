type Handler = (payload: unknown) => Promise<void>;

const handlers = new Map<string, Handler[]>();

export function subscribe(event: string, handler: Handler) {
  handlers.set(event, [...(handlers.get(event) ?? []), handler]);
}

export async function publish(event: string, payload: unknown) {
  for (const handler of handlers.get(event) ?? []) {
    await handler(payload);
  }
}
