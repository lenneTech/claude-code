import { EmailService } from '@lenne.tech/nest-server';
import { Injectable, Logger } from '@nestjs/common';
import { InjectModel } from '@nestjs/mongoose';
import { Cron, CronExpression } from '@nestjs/schedule';
import { Model } from 'mongoose';

import { UserDocument } from '../user/user.model.js';
import { AppointmentDocument } from './appointment.model.js';

/**
 * Reminds users of their appointments the day before
 */
@Injectable()
export class ReminderJob {
  protected readonly logger = new Logger(ReminderJob.name);

  constructor(
    protected readonly emailService: EmailService,
    @InjectModel('Appointment') protected readonly appointmentModel: Model<AppointmentDocument>,
    @InjectModel('User') protected readonly userModel: Model<UserDocument>,
  ) {}

  @Cron(CronExpression.EVERY_HOUR)
  async remind(): Promise<void> {
    const until = new Date(Date.now() + 24 * 60 * 60 * 1000);
    const appointments = await this.appointmentModel.find({ remindedAt: null, startsAt: { $gt: new Date(), $lte: until } }).exec();
    for (const appointment of appointments) {
      // Claimed first, so that a second instance does not send the same reminder
      const claimed = await this.appointmentModel.updateOne({ _id: appointment._id, remindedAt: null }, { $set: { remindedAt: new Date() } }).exec();
      if (claimed.modifiedCount === 0) continue;
      const user = await this.userModel.findById(appointment.userId).exec();
      if (!user) continue;
      await this.emailService.sendMail(user.email, 'Your appointment tomorrow', { text: `${appointment.title}\n${appointment.notes}` });
    }
    this.logger.log(`${appointments.length} reminders handled`);
  }
}
