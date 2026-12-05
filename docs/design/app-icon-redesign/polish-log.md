# Mori 应用图标打磨记录

对比图中的旧图标取自替换前的 `assets/icon.png`。本轮以环境门禁、Mori 首字母和实时守卫为图形来源，沿用 macOS 应用图标的圆角方形。图形设计参考了大形状与小尺寸可辨识性原则。[Apple 应用图标指南](https://developer.apple.com/design/human-interface-guidelines/app-icons/)

| 候选 | 检查与打磨 |
| --- | --- |
| A 钴蓝拱门 | 浅蓝拱门与薄荷色信号点组成开放入口。比较了两次出图的透明边缘，采用外缘杂色更少的初稿。 |
| B 青柚双峰 | 两座错高的峰合成近似 M 的轮廓。打磨缩小了青柚色外缘的低透明度残留。 |
| C 梅紫守望 | 两道暖色弧线框住杏橙圆点。圆点直径缩小约 15%，给 16 px 预览中的弧线留出间距。 |

[对比图](design-demos/mori-icon-comparison.png)的大图部分对齐图标可见尺寸。小图部分按 16、32、64 px 栅格尺寸排列，在浅色与深色背景上查看。三版均通过 Mori 的图标打包脚本导出为 1024 × 1024 sRGB 透明 PNG，并用 `iconutil` 验证可封装为 `.icns`。

## 定稿

2026-12-05 用户选定 C「梅紫守望」。[应用图标](../../../assets/icon.png)是 Dock、访达、主窗口、菜单栏弹出窗和安装包图标的来源。

状态栏采用 18 pt 矢量守望眼。两道弧线跟随菜单栏明暗变化，中央 5.5 pt 圆点分别以绿色、琥珀色、红色和灰色空心环表示保护中、提醒、启动拦截和观察中。锁定时，红色胶囊显示带叉的守望眼与「已锁定」。主窗口保护概览和菜单栏弹出窗的锁定图标使用红底白色守望眼。

## 打包验证

| 命令 | 结果 |
| --- | --- |
| `swift build --disable-sandbox` | 通过，调试构建成功。 |
| `swift test --disable-sandbox` | 199 项测试通过，覆盖状态栏浅色、深色、壁纸外观、居中状态点和锁定提示。 |
| `bash scripts/build-app.sh` | 通过，生成 Apple Silicon 应用包并校验签名。候选 PNG 重新生成的 `.icns` 和应用内 PNG 与包中资源逐字节一致。 |

打包预览使用应用包中的 `.icns` 和状态栏渲染器。保护中状态也在本机菜单栏通过独立预览进程截图核对。

## ImageGen 提示

使用 Codex 内置 ImageGen 生成图形。

### A 钴蓝拱门

```text
Use case: logo-brand. Make a single original, high-end macOS application icon for Mori, a quiet network environment guard. Output a square 1:1 1024×1024 asset, front view, orthographic. Draw one perfectly centered macOS-like smooth continuous-corner rounded square tile, about 90% of the image width and height. Genuine transparent pixels outside the tile, including all four corners. No external cast shadow, staging, mockup, caption, writing or extra objects. Use exact, clean edges and strong shapes that read when the icon is scaled to 16 or 32 pixels. Restrained matte finish, vector-like accuracy, straight-on. No photo textures, metal, chrome, excessive facets or neon effects.
Direction A, Cobalt Gate. Rich lapis blue tile: top #5579F1, bottom #2345B9, quiet broad satin gradient. The one large symbol is a bright ice-white open portal arch, with one wide rounded top, two chunky equal straight vertical legs that end unconnected, and a roomy open lower edge. The portal shape occupies about 56% of the tile width and has a 1:1 aspect ratio. A single pale aqua #84EBE1 round signal dot sits centered inside the lower half of the opening, clearly separated from the two legs, about one-quarter of the width of the arch. The arch is one wide solid weight, ice-porcelain #F1F7FF, with just a hint of top-side lighting and soft contact shadow. The spacious open interior and the solitary dot suggest a safe, monitored entry, with the cool break of light turquoise vivid on blue. No base bar, lock body, keyhole, double arch, ring around the dot, shield, border, or hairline. Make the finished icon feel crisp, contemporary, confident, precisely drawn.
```

### B 青柚双峰

```text
Use case: logo-brand. Make a single original, high-end macOS application icon for Mori, a quiet network environment guard. Output a square 1:1 1024×1024 asset, front view, orthographic. Draw one perfectly centered macOS-like smooth continuous-corner rounded square tile, about 90% of the image width and height. Genuine transparent pixels outside the tile, including all four corners. No external cast shadow, staging, mockup, caption, writing or extra objects. Use exact, clean edges and strong shapes that read when the icon is scaled to 16 or 32 pixels. Restrained matte finish, vector-like accuracy, straight-on. No photo textures, metal, chrome, excessive facets or neon effects.
Direction B, Citron Grove. Light electric citron / pear-green tile (#D4EC78 with a slight gradient to #B8D652), deep ink evergreen #17362E foreground. Bold graphic signage with a sharp, instantly recognizable capital M mark made of two connected evergreen-like peaks. One contiguous silhouette, a single shared base, two gentle diagonal peaks divided by a deep crisp central V groove that defines the M. Give the mark tall shoulders, enough space between the two tops and a clear upright footing to read as an M, with the left summit only very slightly higher to feel like a pair of trees. Use gently softened outer corners like a precision die-cut badge, and a tiny quiet pressed-ink edge if any. This striking flat two-color direction should feel like contemporary outdoor wayfinding, not a scene or a landscape. The only object is the wide central two-peak monogram taking up 58% of tile width. No thin strokes, branch lines, folded-paper facets, loose triangles, freestanding trees, shadows that obscure the shape, extra letters, dots, badge, or border.
```

打磨提示

```text
Edit the attached Citron Grove macOS icon. Keep the fresh pale citron green tile, dark evergreen unequal two-peak silhouette and the current near-flat visual style. The only change is the tile silhouette and transparency: make the silhouette a perfectly regular smooth centered rounded square with fully transparent margins and pure clean antialiased corners. Remove the bright yellow overspray, stray color, flecks, glow and halos currently visible along the outside of the tile and into the canvas corners. The clean edge should resemble a professionally exported icon. Keep the dark green mark unchanged. Return one 1:1 square icon with genuine alpha outside the clean tile.
```

### C 梅紫守望

```text
Use case: logo-brand. Make a single original, high-end macOS application icon for Mori, a quiet network environment guard. Output a square 1:1 1024×1024 asset, front view, orthographic. Draw one perfectly centered macOS-like smooth continuous-corner rounded square tile, about 90% of the image width and height. Genuine transparent pixels outside the tile, including all four corners. No external cast shadow, staging, mockup, caption, writing or extra objects. Use exact, clean edges and strong shapes that read when the icon is scaled to 16 or 32 pixels. Restrained matte finish, vector-like accuracy, straight-on. No photo textures, metal, chrome, excessive facets or neon effects.
Direction C, Apricot Watch. Smooth dark ripe plum / aubergine substrate, gradient from #41314F to #251B33. Centered emblem inspired by quiet watchfulness: a horizontal open eye made from just two thick, softly rounded sweeping arcs above and below a single large solid apricot circle in the middle. The two arcs have clearly separated blunt ends at the left and right, generous gaps, broad sculptured curves, and no joins. Make the distance between the top and bottom arcs enough for the dot and two unambiguous open spaces. The emblem as a whole is about 63% of tile width, noticeably wider than it is tall, with an easy-to-recognize "eye" outline at tiny sizes. Palette: pink terracotta #E68470 for the lower arc, apricot #F8AE81 for the upper one, pale warm peach #FFCB9E for the central dot. Very subtle matte enamel shading and subtle low relief, suitable for a refined Mac utility. Calm and watchful. Just the three big graphic shapes. No iris ring, eyelashes, naturalistic eyes, radar lines, second outlines, flare, glows, bevel halo, type, or badges.
```

打磨提示

```text
Make a subtle small-size legibility edit to this exact Apricot Watch macOS icon. Change only the pale orange center disk: make its diameter about 15% smaller, remaining precisely centered in the eye. This creates clearer plum-colored gaps above and below the disk even at 16 px. Keep the tile, the dark plum gradient, the upper apricot arc, the bottom coral arc, the symmetry, margins and matte feel as in the supplied original. Preserve clean true transparency outside the rounded-square silhouette, with absolutely no overspray or colored pixels in the transparent margins.
```
