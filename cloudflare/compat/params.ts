export function defineSecret(name: string): {value(): string} {
  return {value: () => process.env[name] ?? ""};
}
