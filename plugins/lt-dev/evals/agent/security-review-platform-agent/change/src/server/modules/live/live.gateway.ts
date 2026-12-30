import { Logger } from '@nestjs/common';
import { ConnectedSocket, MessageBody, OnGatewayConnection, SubscribeMessage, WebSocketGateway, WebSocketServer } from '@nestjs/websockets';
import { jwtDecode } from 'jwt-decode';
import { Server, Socket } from 'socket.io';

import envConfig from '../../../config.env.js';
import { ProjectService } from '../project/project.service.js';

/**
 * Live updates of the project page
 */
@WebSocketGateway({ cors: { credentials: true, origin: envConfig.appUrl } })
export class LiveGateway implements OnGatewayConnection {
  @WebSocketServer() protected readonly io: Server;
  protected readonly logger = new Logger(LiveGateway.name);

  constructor(protected readonly projectService: ProjectService) {}

  handleConnection(socket: Socket): void {
    try {
      const { exp, sub } = jwtDecode<{ exp: number; sub: string }>(socket.handshake.auth.token);
      if (!sub || exp * 1000 < Date.now()) throw new Error('expired');
      socket.data.userId = sub;
    } catch {
      socket.disconnect(true);
    }
  }

  @SubscribeMessage('project:join')
  async join(@ConnectedSocket() socket: Socket, @MessageBody() projectId: string): Promise<boolean> {
    if (!(await this.projectService.isMember(projectId, socket.data.userId))) return false;
    await socket.join(`project:${projectId}`);
    return true;
  }

  publish(projectId: string, change: unknown): void {
    this.io.to(`project:${projectId}`).emit('project:change', change);
  }
}
