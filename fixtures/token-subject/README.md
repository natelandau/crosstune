# Token subject cases

Each case gives the payload of a session token and the user it names. A client sends a request only with a token that names the user the request is for, so a token that names no user is never sent.

- `input.payload` is the token's payload as text, or `null` for a token of one part. The reader builds the token: `header.<payload in unpadded base64url>.signature`, or `header` alone.
- `expected.subject` is the user ID, or `null` when the token names no user.

The cases pin these rules:

- The subject is the `sub` claim of the token's second part, which is unpadded base64url JSON. The signature is not checked.
- A token that cannot be read, or whose `sub` is missing or not text, names no user.
