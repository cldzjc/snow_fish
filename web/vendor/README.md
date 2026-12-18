# 视频压缩打包脚本

`skneo-video-compress.min.js` 是 `tool/video_compress/src.js` 用 esbuild 打出来的浏览器包，
基于 [mediabunny](https://github.com/Vanilagy/mediabunny) 1.66.8（MPL-2.0，许可证见同目录
`mediabunny-LICENSE.txt`）。`web/index.html` 只在用户真的上传视频时才加载它，不影响首屏。

修改 `src.js` 后这样重新生成（任意临时目录里执行）：

```powershell
npm install mediabunny@1.66.8 esbuild
npx esbuild <repo>\tool\video_compress\src.js --bundle --minify --format=iife --target=es2020 `
  --outfile=<repo>\web\vendor\skneo-video-compress.min.js
```
