import { Prop, Schema, SchemaFactory } from '@nestjs/mongoose';
import { Document, Types } from 'mongoose';

/** A signed-in device. The auth guard accepts a request as long as its session exists (30 days). */
@Schema({ timestamps: true })
export class Session {
  @Prop({ expires: 0, required: true, type: Date })
  expiresAt: Date;

  @Prop({ index: true, required: true, type: Types.ObjectId })
  userId: Types.ObjectId;
}

export type SessionDocument = Document & Session;
export const SessionSchema = SchemaFactory.createForClass(Session);
