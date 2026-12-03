export interface AuthUser {
  id: string;
  deviceId: string | null;
}

export interface PublicUser {
  id: string;
  email: string;
  hasPassword: boolean;
  appleLinked: boolean;
  createdAt: string;
  lastLoginAt: string | null;
}
