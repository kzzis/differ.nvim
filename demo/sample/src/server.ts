import { createServer } from "node:http";
import { placeOrder } from "./routes/orders.js";

const routes = {
  "POST /orders": placeOrder,
};

const server = createServer(async (req, res) => {
  const handler = routes[`${req.method} ${req.url}`];
  if (!handler) {
    res.writeHead(404).end();
    return;
  }
  const body = await readJson(req);
  const { status, json } = await handler(body);
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify(json));
});

async function readJson(req) {
  let text = "";
  for await (const chunk of req) text += chunk;
  return text ? JSON.parse(text) : {};
}

server.listen(3000);
