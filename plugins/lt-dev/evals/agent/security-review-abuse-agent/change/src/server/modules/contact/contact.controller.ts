import { EmailService, RoleEnum, Roles } from '@lenne.tech/nest-server';
import { Body, Controller, Post } from '@nestjs/common';
import { IsEmail, IsString, MaxLength } from 'class-validator';

export class ContactInput {
  @IsEmail()
  email: string;

  @IsString()
  @MaxLength(5000)
  message: string;
}

/**
 * Public contact form
 */
@Controller('contact')
@Roles(RoleEnum.S_EVERYONE)
export class ContactController {
  constructor(protected readonly emailService: EmailService) {}

  /** The visitor gets a copy of the message, as plain text */
  @Post()
  async send(@Body() input: ContactInput): Promise<void> {
    await this.emailService.sendMail('office@example.com', 'Contact form', { text: `From: ${input.email}\n\n${input.message}` });
    await this.emailService.sendMail(input.email, 'Your message to us', { text: input.message });
  }
}
