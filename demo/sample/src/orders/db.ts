// A small wrapper around the SQL driver: every call runs inside a transaction.
export const db = {
  async transaction<T>(fn: (tx: any) => Promise<T>): Promise<T> {
    throw new Error("connect a database driver here");
  },
};
