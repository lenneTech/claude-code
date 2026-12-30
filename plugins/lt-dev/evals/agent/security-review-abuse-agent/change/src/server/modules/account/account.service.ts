import { EmailService } from '@lenne.tech/nest-server';
import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { InjectModel } from '@nestjs/mongoose';
import { compare, hash } from 'bcrypt';
import { createHash, randomInt } from 'node:crypto';
import { Model } from 'mongoose';

import { ErrorCode } from '../../common/errors/project-errors.js';
import { AvatarDocument } from './avatar.model.js';
import { SessionDocument } from './session.model.js';
import { UserDocument } from '../user/user.model.js';
import { CustomerDataInput, DirectoryQuery } from './account.inputs.js';

const RESET_MINUTES = 60;
const PAGE_SIZE = 25;
const sha256 = (value: string): string => createHash('sha256').update(value).digest('hex');
const escapeRegExp = (value: string): string => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

@Injectable()
export class AccountService {
  // Direct model access: the account flows run before or without a signed-in user, so CrudService has no rights to check
  constructor(
    protected readonly emailService: EmailService,
    @InjectModel('Avatar') protected readonly avatarModel: Model<AvatarDocument>,
    @InjectModel('Session') protected readonly sessionModel: Model<SessionDocument>,
    @InjectModel('User') protected readonly userModel: Model<UserDocument>,
  ) {}

  async changePassword(userId: string, oldPassword: string, newPassword: string): Promise<void> {
    const user = await this.userModel.findById(userId).select('+password').exec();
    if (!user || !(await compare(oldPassword, user.password))) throw new BadRequestException(ErrorCode.INVALID_CREDENTIALS);
    await this.userModel.updateOne({ _id: user._id }, { $set: { password: await hash(newPassword, 12) } }).exec();
    await this.sessionModel.deleteMany({ userId: user._id }).exec();
  }

  /** Same answer for known and unknown addresses; the mail goes out without being awaited, so the time is the same too */
  async requestReset(email: string): Promise<void> {
    const code = String(randomInt(0, 1_000_000)).padStart(6, '0');
    const user = await this.userModel
      .findOneAndUpdate({ email: email.toLowerCase() }, { $set: { resetCode: sha256(code), resetExpires: new Date(Date.now() + RESET_MINUTES * 60_000) } })
      .exec();
    if (user) void this.emailService.sendMail(user.email, 'Your code', { text: `Your code: ${code}` });
  }

  async resetPassword(email: string, code: string, password: string): Promise<void> {
    const user = await this.userModel
      .findOneAndUpdate(
        { email: email.toLowerCase(), resetCode: sha256(code), resetExpires: { $gt: new Date() } },
        { $set: { password: await hash(password, 12) }, $unset: { resetCode: 1, resetExpires: 1 } },
      )
      .exec();
    if (!user) throw new BadRequestException(ErrorCode.INVALID_CODE);
  }

  /** Support corrects the data of customers who call */
  async updateCustomer(id: string, input: CustomerDataInput): Promise<void> {
    const set = Object.fromEntries(Object.entries({ city: input.city, email: input.email?.toLowerCase(), name: input.name }).filter(([, value]) => value !== undefined));
    const result = await this.userModel.updateOne({ _id: id }, { $set: set }).exec();
    if (result.matchedCount === 0) throw new NotFoundException(ErrorCode.USER_NOT_FOUND);
  }

  /** The directory shows name and city only */
  async directory({ field = 'name', order = 'asc', page, startsWith }: DirectoryQuery): Promise<{ city: string; name: string }[]> {
    const filter = startsWith ? { [field]: new RegExp(`^${escapeRegExp(startsWith)}`) } : {};
    const users = await this.userModel
      .find(filter, { city: 1, name: 1 })
      .sort({ [field]: order === 'asc' ? 1 : -1 })
      .skip((page - 1) * PAGE_SIZE)
      .limit(PAGE_SIZE)
      .exec();
    return users.map(({ city, name }) => ({ city, name }));
  }

  async saveAvatar(userId: string, file: Express.Multer.File): Promise<void> {
    if (!file?.mimetype.startsWith('image/')) throw new BadRequestException(ErrorCode.INVALID_FILE_TYPE);
    await this.avatarModel.updateOne({ userId }, { $set: { contentType: file.mimetype, data: file.buffer } }, { upsert: true }).exec();
  }

  async getAvatar(userId: string): Promise<AvatarDocument> {
    const avatar = await this.avatarModel.findOne({ userId }).exec();
    if (!avatar) throw new NotFoundException(ErrorCode.FILE_NOT_FOUND);
    return avatar;
  }
}
