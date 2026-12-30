import { hash } from 'bcrypt';
import { Db } from 'mongodb';

/** Runs on every stage at the first start */
export async function up(db: Db): Promise<void> {
  const users = db.collection('users');
  if (await users.findOne({ roles: 'admin' })) return;
  await users.insertOne({ createdAt: new Date(), email: 'admin@example.com', password: await hash('Start-2026!', 12), roles: ['admin'], verified: true });
}

export async function down(db: Db): Promise<void> {
  await db.collection('users').deleteOne({ email: 'admin@example.com' });
}
