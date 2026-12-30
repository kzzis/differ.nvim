const API = "https://payments.example.com/v1/charges";

export async function chargeCard(cardToken: string, amount: number) {
  const res = await fetch(API, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ source: cardToken, amount, currency: "jpy" }),
  });
  if (!res.ok) {
    throw new Error(`payment declined (${res.status})`);
  }
  return (await res.json()) as { id: string };
}
