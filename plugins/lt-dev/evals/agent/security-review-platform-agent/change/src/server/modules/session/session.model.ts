import { Prop, Schema, SchemaFactory } from '@nestjs/mongoose';
import { Document, Types } from 'mongoose';

@Schema({ timestamps: true })
export class Session {
  /** Name of the device, for example "Firefox on Windows" */
  @Prop({ type: String })
  device: string;

  @Prop({ expires: 0, required: true, type: Date })
  expiresAt: Date;

  /** The value of the session cookie */
  @Prop({ index: true, required: true, type: String, unique: true })
  token: string;

  @Prop({ index: true, required: true, type: Types.ObjectId })
  userId: Types.ObjectId;
}

export type SessionDocument = Document & Session;
export const SessionSchema = SchemaFactory.createForClass(Session);
