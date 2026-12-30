import { Prop, Schema, SchemaFactory } from '@nestjs/mongoose';
import { Document, Types } from 'mongoose';

@Schema({ timestamps: true })
export class Avatar {
  @Prop({ required: true, type: String })
  contentType: string;

  @Prop({ required: true, type: Buffer })
  data: Buffer;

  @Prop({ required: true, type: Types.ObjectId, unique: true })
  userId: Types.ObjectId;
}

export type AvatarDocument = Avatar & Document;
export const AvatarSchema = SchemaFactory.createForClass(Avatar);
