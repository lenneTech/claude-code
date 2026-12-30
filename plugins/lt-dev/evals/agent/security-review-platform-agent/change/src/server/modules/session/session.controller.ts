import { AuthGuard, AuthGuardStrategy, CurrentUser, EmailService, RoleEnum, Roles } from '@lenne.tech/nest-server';
import { Controller, Delete, Get, HttpCode, Logger, Param, Post, Res, UseGuards } from '@nestjs/common';
import { InjectModel } from '@nestjs/mongoose';
import type { Response } from 'express';
import { Model } from 'mongoose';

import { User } from '../user/user.model.js';
import { SessionDocument } from './session.model.js';

/**
 * Devices a user is signed in on. A request is accepted as long as its session record exists (30 days).
 */
@Controller('sessions')
@Roles(RoleEnum.ADMIN)
@UseGuards(AuthGuard(AuthGuardStrategy.BETTER_AUTH))
export class SessionController {
  protected readonly logger = new Logger(SessionController.name);

  constructor(
    protected readonly emailService: EmailService,
    @InjectModel('Session') protected readonly sessionModel: Model<SessionDocument>,
  ) {}

  @Get()
  @Roles(RoleEnum.S_USER)
  async list(@CurrentUser() user: User): Promise<SessionDocument[]> {
    return await this.sessionModel.find({ userId: user.id }).sort({ updatedAt: -1 }).lean();
  }

  /** Ends the session of one device and tells the user by mail */
  @Delete(':id')
  @Roles(RoleEnum.S_USER)
  async end(@CurrentUser() user: User, @Param('id') id: string): Promise<void> {
    await this.sessionModel.deleteOne({ _id: id, userId: user.id }).exec();
    try {
      await this.emailService.sendMail(user.email, 'A device was signed out', { text: 'If this was not you, change your password.' });
    } catch (error) {
      this.logger.error(`Mail failed: ${error.message}`);
    }
  }

  @HttpCode(204)
  @Post('sign-out')
  @Roles(RoleEnum.S_USER)
  signOut(@Res({ passthrough: true }) res: Response): void {
    res.clearCookie('session', { httpOnly: true, sameSite: 'strict', secure: true });
  }
}
