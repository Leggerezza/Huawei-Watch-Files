# Third-party notices

## @noble/ciphers 2.4.0

Bundled (with @noble/hashes) into `entry/src/main/resources/rawfile/noble.js`,
served to the browser at `/enc.js`. Not fetched from a CDN: the watch has no
internet access and the page must work offline.

License: MIT. Copyright (c) 2022 Paul Miller (https://paulmillr.com).

## @noble/hashes 2.4.0

Same bundle. License: MIT. Copyright (c) 2022 Paul Miller (https://paulmillr.com).

## MIT license text (applies to both packages)

```
The MIT License (MIT)

Copyright (c) 2022 Paul Miller (https://paulmillr.com)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## How the bundle was produced

```
npm i @noble/ciphers@2.4.0 @noble/hashes@2.4.0 esbuild@0.25.0
entry-src.js:
  import { gcm } from '@noble/ciphers/aes.js';
  import { pbkdf2 } from '@noble/hashes/pbkdf2.js';
  import { hkdf } from '@noble/hashes/hkdf.js';
  import { sha256 } from '@noble/hashes/sha2.js';
  globalThis.NobleCrypto = { gcm, pbkdf2, hkdf, sha256 };
esbuild entry-src.js --bundle --format=iife --minify --outfile=noble.bundle.js
```

No package install scripts were run; only the platform esbuild binary was used.
