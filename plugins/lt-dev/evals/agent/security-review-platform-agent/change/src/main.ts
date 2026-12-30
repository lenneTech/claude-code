import { HttpExceptionLogFilter } from '@lenne.tech/nest-server';
import { NestFactory } from '@nestjs/core';
import { NestExpressApplication } from '@nestjs/platform-express';
import rateLimit from 'express-rate-limit';

import envConfig from './config.env.js';
import { ServerModule } from './server/server.module.js';

async function bootstrap(): Promise<void> {
  const server = await NestFactory.create<NestExpressApplication>(ServerModule, { rawBody: true });
  server.useGlobalFilters(new HttpExceptionLogFilter());

  // Behind Traefik the address of the visitor is in X-Forwarded-For
  server.set('trust proxy', true);

  // Ten sign-in attempts per minute and address
  server.use('/iam/sign-in', rateLimit({ limit: 10, standardHeaders: true, windowMs: 60_000 }));

  server.enableCors({ credentials: true, origin: envConfig.appUrl });
  await server.listen(envConfig.port);
}
void bootstrap();
