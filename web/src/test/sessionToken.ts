/** A part of a JWT: `text` as unpadded base64url. */
export function encodeTokenPart(text: string): string {
  return btoa(String.fromCharCode(...new TextEncoder().encode(text)))
    .replace(/=+$/, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
}

/** An unsigned JWT whose subject is `userId`, shaped like a Clerk session token. */
export function sessionToken(userId: string): string {
  const encode = (value: object) => encodeTokenPart(JSON.stringify(value))
  return `${encode({ alg: 'none', typ: 'JWT' })}.${encode({ sub: userId })}.sig`
}
