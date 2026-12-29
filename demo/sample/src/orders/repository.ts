import { db } from "./db.js";

export type NewOrder = {
  customerId: string;
  items: { sku: string; quantity: number }[];
  paymentId: string;
  total: number;
};

export async function saveOrder(order: NewOrder) {
  return db.transaction(async (tx) => {
    const id = await tx.insert("orders", {
      customer_id: order.customerId,
      payment_id: order.paymentId,
      total: order.total,
      status: "placed",
    });
    for (const item of order.items) {
      await tx.insert("order_items", { order_id: id, sku: item.sku, quantity: item.quantity });
    }
    return { id, ...order, status: "placed" };
  });
}
