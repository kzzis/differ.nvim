import { db } from "../orders/db.js";

type Item = { sku: string; quantity: number };

export async function reserveStock(items: Item[]) {
  return db.transaction(async (tx) => {
    let total = 0;
    for (const item of items) {
      const product = await tx.get("SELECT stock, price FROM products WHERE sku = ? FOR UPDATE", item.sku);
      if (!product || product.stock < item.quantity) {
        return { ok: false as const, sku: item.sku };
      }
      await tx.run("UPDATE products SET stock = stock - ? WHERE sku = ?", item.quantity, item.sku);
      total += product.price * item.quantity;
    }
    const id = await tx.insert("reservations", { items: JSON.stringify(items), total });
    return { ok: true as const, id, total };
  });
}

export async function releaseStock(reservationId: number) {
  return db.transaction(async (tx) => {
    const r = await tx.get("SELECT items FROM reservations WHERE id = ?", reservationId);
    for (const item of JSON.parse(r.items) as Item[]) {
      await tx.run("UPDATE products SET stock = stock + ? WHERE sku = ?", item.quantity, item.sku);
    }
    await tx.run("DELETE FROM reservations WHERE id = ?", reservationId);
  });
}
