import { reserveStock, releaseStock } from "../inventory/stock.js";
import { chargeCard } from "../payments/charge.js";
import { saveOrder } from "../orders/repository.js";
import { publish } from "../events/bus.js";

type OrderRequest = {
  customerId: string;
  items: { sku: string; quantity: number }[];
  cardToken: string;
};

export async function placeOrder(body: OrderRequest) {
  if (!body.customerId || !body.items?.length) {
    return { status: 400, json: { error: "customerId and items are required" } };
  }

  const reservation = await reserveStock(body.items);
  if (!reservation.ok) {
    return { status: 409, json: { error: `out of stock: ${reservation.sku}` } };
  }

  try {
    const payment = await chargeCard(body.cardToken, reservation.total);
    const order = await saveOrder({
      customerId: body.customerId,
      items: body.items,
      paymentId: payment.id,
      total: reservation.total,
    });
    await publish("order.placed", { orderId: order.id });
    return { status: 201, json: order };
  } catch (err) {
    await releaseStock(reservation.id);
    return { status: 402, json: { error: String(err) } };
  }
}
