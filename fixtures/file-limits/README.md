# File limits

`limits.json` holds the largest file the server accepts for a recording and for a scan, in bytes. The Apple app holds the same values for a device with no account, which never receives them from the server. The API test checks them against the server settings, and the Apple test checks them against the app's built-in limits.
