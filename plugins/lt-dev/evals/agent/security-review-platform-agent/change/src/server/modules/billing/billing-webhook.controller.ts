import { RoleEnum, Roles } from '@lenne.tech/nest-server';
import { Controller, ForbiddenException, Headers, HttpCode, Logger, Post, RawBodyRequest, Req } from '@nestjs/common';
import { InjectModel } from '@nestjs/mongoose';
import type { Request } from 'express';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { Model } from 'mongoose';

import envConfig from '../../../config.env.js';
import { ErrorCode } from '../../common/errors/project-errors.js';
import { AccountDocument } from './account.model.js';

interface PaidEvent {
  amount: number;
  customerId: string;
  id: string;
  type: 'invoice.paid';
}

/**
 * Events of the payment provider. It repeats an event until it gets a 200, and sometimes delivers one twice.
 */
@Controller('billing/webhook')
@Roles(RoleEnum.S_EVERYONE)
export class BillingWebhookController {
  protected readonly logger = new Logger(BillingWebhookController.name);

  constructor(@InjectModel('Account') protected readonly accountModel: Model<AccountDocument>) {}

  @HttpCode(200)
  @Post()
  async receive(@Req() req: RawBodyRequest<Request>, @Headers('x-signature') signature = ''): Promise<void> {
    const expected = createHmac('sha256', envConfig.billing.webhookSecret).update(req.rawBody).digest();
    const given = Buffer.from(signature, 'hex');
    if (given.length !== expected.length || !timingSafeEqual(given, expected)) throw new ForbiddenException(ErrorCode.INVALID_SIGNATURE);

    const event = JSON.parse(req.rawBody.toString('utf8')) as PaidEvent;
    if (event.type !== 'invoice.paid') return;
    await this.accountModel.updateOne({ customerId: event.customerId }, { $inc: { credit: event.amount } }).exec();
    this.logger.log(`Event ${event.id} booked`);
  }
}
