import { Prop, Schema, SchemaFactory } from '@nestjs/mongoose';
import { Document } from 'mongoose';

@Schema({ timestamps: true })
export class Account {
  @Prop({ default: 0, type: Number })
  credit: number;

  @Prop({ required: true, type: String, unique: true })
  customerId: string;
}

export type AccountDocument = Account & Document;
export const AccountSchema = SchemaFactory.createForClass(Account);
