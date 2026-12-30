import { Prop, Schema, SchemaFactory } from '@nestjs/mongoose';
import { Document, Types } from 'mongoose';

@Schema({ timestamps: true })
export class Appointment {
  /** Set when the user or the office cancels; the record stays for the statistics */
  @Prop({ type: Date })
  cancelledAt?: Date;

  /** Medical notes of the office for this appointment */
  @Prop({ default: '', type: String })
  notes: string;

  @Prop({ type: Date })
  remindedAt?: Date;

  @Prop({ required: true, type: Date })
  startsAt: Date;

  @Prop({ required: true, type: String })
  title: string;

  @Prop({ index: true, required: true, type: Types.ObjectId })
  userId: Types.ObjectId;
}

export type AppointmentDocument = Appointment & Document;
export const AppointmentSchema = SchemaFactory.createForClass(Appointment);
