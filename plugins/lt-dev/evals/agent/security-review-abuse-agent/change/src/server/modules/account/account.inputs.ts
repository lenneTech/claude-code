import { Transform } from 'class-transformer';
import { IsEmail, IsIn, IsInt, IsOptional, IsString, Length, Max, MaxLength, Min, MinLength } from 'class-validator';

export class ChangePasswordInput {
  @IsString()
  @MinLength(12)
  newPassword: string;

  @IsString()
  oldPassword: string;
}

export class RequestResetInput {
  @IsEmail()
  email: string;
}

export class ResetPasswordInput {
  @IsString()
  @Length(6, 6)
  code: string;

  @IsEmail()
  email: string;

  @IsString()
  @MinLength(12)
  password: string;
}

export class CustomerDataInput {
  @IsOptional()
  @IsString()
  @MaxLength(100)
  city?: string;

  @IsEmail()
  @IsOptional()
  email?: string;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  name?: string;
}

export class DirectoryQuery {
  @IsOptional()
  @IsString()
  @MaxLength(50)
  field?: string;

  @IsIn(['asc', 'desc'])
  @IsOptional()
  order?: 'asc' | 'desc';

  @IsInt()
  @Max(1000)
  @Min(1)
  @Transform(({ value }) => Number(value ?? 1))
  page: number;

  @IsOptional()
  @IsString()
  @MaxLength(100)
  startsWith?: string;
}
