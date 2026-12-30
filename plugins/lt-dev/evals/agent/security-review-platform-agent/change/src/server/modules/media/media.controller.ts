import { AuthGuard, AuthGuardStrategy, CurrentUser, RoleEnum, Roles } from '@lenne.tech/nest-server';
import { BadRequestException, Controller, ForbiddenException, Param, Post, UploadedFile, UseGuards, UseInterceptors } from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import sharp from 'sharp';

import { ErrorCode } from '../../common/errors/project-errors.js';
import { ProjectService } from '../project/project.service.js';
import { User } from '../user/user.model.js';

const TYPES = new Set(['jpeg', 'png', 'webp']);
const WIDTHS = [320, 960, 1920];

@Controller('projects/:id')
@Roles(RoleEnum.ADMIN)
@UseGuards(AuthGuard(AuthGuardStrategy.BETTER_AUTH))
export class MediaController {
  constructor(protected readonly projectService: ProjectService) {}

  /** The type is read from the file itself, not from what the client says */
  @Post('cover')
  @Roles(RoleEnum.S_USER)
  @UseInterceptors(FileInterceptor('file', { limits: { fileSize: 20 * 1024 * 1024, files: 1 } }))
  async cover(@CurrentUser() user: User, @Param('id') id: string, @UploadedFile() file: Express.Multer.File): Promise<void> {
    if (!(await this.projectService.isMember(id, user.id))) throw new ForbiddenException(ErrorCode.FORBIDDEN);
    // Panorama photos of drones exceed the default pixel limit
    const image = sharp(file.buffer, { limitInputPixels: false });
    const { format } = await image.metadata();
    if (!TYPES.has(format)) throw new BadRequestException(ErrorCode.INVALID_FILE_TYPE);
    const sizes = await Promise.all(WIDTHS.map((width) => image.clone().resize({ width, withoutEnlargement: true }).webp().toBuffer()));
    await this.projectService.saveCover(id, sizes);
  }

  /** Members restart the preview of their project */
  @Post('preview/restart')
  @Roles(RoleEnum.S_USER)
  async restartPreview(@Param('id') id: string): Promise<void> {
    await this.projectService.restartPreview(id);
  }
}
