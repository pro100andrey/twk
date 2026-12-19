import { measure } from './frames';

export function run(): Promise<void> {
  return measure();
}
