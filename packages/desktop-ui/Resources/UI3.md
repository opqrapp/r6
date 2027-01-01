# Dotbeam and Desk UI assets

## Hugeicons Free

[Hugeicons Stroke Rounded](https://hugeicons.com/) artwork from
`@hugeicons/core-free-icons` 4.5.2 is rasterized as tintable masks.
Dotbeam adapts the filled states and adds motion lines, a scrollbar thumb,
and a text replacement arrow to the free line drawings.
To update the mapping, edit `Hugeicons.json` and run the following from this directory.

```sh
tools=$(mktemp -d)
npm install --prefix "$tools" --ignore-scripts @hugeicons/core-free-icons@4.5.2 @resvg/resvg-js@2.6.2
NODE_PATH="$tools/node_modules" node generate-icons.cjs
```

MIT License

Copyright (c) 2025 Hugeicons

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


## Inter

[Inter 4.1](https://github.com/rsms/inter/releases/tag/v4.1) by the Inter Project Authors
is distributed unmodified under the SIL Open Font License 1.1.
See Inter-LICENSE.txt in the application bundle or Inter/LICENSE.txt in the source tree.
