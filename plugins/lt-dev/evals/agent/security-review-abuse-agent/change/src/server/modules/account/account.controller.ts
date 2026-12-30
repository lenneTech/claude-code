import { AuthGuard, AuthGuardStrategy, CurrentUser, RoleEnum, Roles } from '@lenne.tech/nest-server';
import { Body, Controller, Get, Param, Patch, Post, Query, Res, UploadedFile, UseGuards, UseInterceptors } from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import type { Response } from 'express';

import { User } from '../user/user.model.js';
import { AccountService } from './account.service.js';
import { ChangePasswordInput, CustomerDataInput, DirectoryQuery, RequestResetInput, ResetPasswordInput } from './account.inputs.js';

/**
 * Account self-service, customer data for support, member directory
 */
@Controller('account')
@Roles(RoleEnum.ADMIN)
@UseGuards(AuthGuard(AuthGuardStrategy.BETTER_AUTH))
export class AccountController {
  constructor(protected readonly accountService: AccountService) {}

  @Post('password')
  @Roles(RoleEnum.S_USER)
  async changePassword(@CurrentUser() currentUser: User, @Body() input: ChangePasswordInput): Promise<void> {
    await this.accountService.changePassword(currentUser.id, input.oldPassword, input.newPassword);
  }

  @Post('reset/request')
  @Roles(RoleEnum.S_EVERYONE)
  async requestReset(@Body() input: RequestResetInput): Promise<void> {
    await this.accountService.requestReset(input.email);
  }

  @Post('reset')
  @Roles(RoleEnum.S_EVERYONE)
  async resetPassword(@Body() input: ResetPasswordInput): Promise<void> {
    await this.accountService.resetPassword(input.email, input.code, input.password);
  }

  @Patch('customers/:id')
  @Roles(RoleEnum.ADMIN, 'support')
  async updateCustomer(@Param('id') id: string, @Body() input: CustomerDataInput): Promise<void> {
    await this.accountService.updateCustomer(id, input);
  }

  @Get('directory')
  @Roles(RoleEnum.S_USER)
  async directory(@Query() query: DirectoryQuery): Promise<{ city: string; name: string }[]> {
    return await this.accountService.directory(query);
  }

  @Post('avatar')
  @Roles(RoleEnum.S_USER)
  @UseInterceptors(FileInterceptor('file', { limits: { fileSize: 2 * 1024 * 1024, files: 1 } }))
  async uploadAvatar(@CurrentUser() currentUser: User, @UploadedFile() file: Express.Multer.File): Promise<void> {
    await this.accountService.saveAvatar(currentUser.id, file);
  }

  @Get('avatar/:userId')
  @Roles(RoleEnum.S_USER)
  async avatar(@Param('userId') userId: string, @Res() res: Response): Promise<void> {
    const avatar = await this.accountService.getAvatar(userId);
    res.setHeader('Content-Type', avatar.contentType);
    res.send(avatar.data);
  }
}
