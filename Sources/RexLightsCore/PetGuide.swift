/// How to make a pet pack. Written to `pets/README.md` and sent as the MCP
/// server's instructions, so people and models read the same thing.
public enum PetGuide {
    public static var markdown: String { L(english, chinese) }

    /// Shorter lead-in for the MCP server's `instructions`, then the full guide.
    public static var mcpInstructions: String {
        L("""
        Rex Lights is a macOS desktop pet + light bar showing the state of every agent in Rex. These tools give it a pet you draw yourself.
        Flow: pet_list to see the pets → pet_get one as a reference (include_files=true returns its SVG sources) → pet_save your drawing (it switches to it by default) → look at the preview image that comes back, fix what's off, pet_save again.
        Prefer SVG (plain text: square viewBox, transparent background, character centered, feet on the bottom edge).

        """, """
        Rex Lights 是一个 macOS 桌面宠物 + 灯条，显示 Rex 里各 agent 的状态。用这些工具可以给它换一只自己画的宠物。
        流程：pet_list 看现有宠物 → pet_get 读一只当参考（include_files=true 可拿到 SVG 源码）→ 画好后 pet_save（默认保存后立即切换）→ 看返回的预览图，不满意就改了再 pet_save。
        画图首选 SVG（直接写文本，正方形 viewBox、透明背景、角色居中、脚贴底边）。

        """) + markdown
    }

    private static let example = """
    ```json
    {
      "size": 80,
      "moods": {
        "sleeping": { "frames": ["sleeping-1.svg", "sleeping-2.svg"], "fps": 1.5 },
        "working":  { "frames": ["working-1.svg", "working-2.svg"], "fps": 6 },
        "needsYou": { "frames": ["alert.gif"], "motion": "hop" },
        "failed":   "failed.svg",
        "happy":    "happy.svg",
        "offline":  "offline.svg"
      }
    }
    ```
    """

    private static let english = """
    # Rex Lights pet packs

    Each folder here is one pet; the folder name is the pet's name. It holds `pet.json` and images (SVG / PNG / GIF / JPG).
    Edit a file and the desktop pet updates right away; versions that get overwritten move to `_Archive/`. The built-in pets (Rexy, Orange Cat, Glimmer, Inko, Beep) live next door in `../built-in pets/`, read-only; copy one in here under a new name to make it your own. Glowblob is drawn in code and has no files.

    ## pet.json

    \(example)

    - `size`: side length on screen in points, 32–200, default 80. Images are fit into a square.
    - `moods`: at least one mood. Missing moods borrow `sleeping` (or the first mood drawn) but keep their own motion.

    | Mood | When | Default motion |
    | --- | --- | --- |
    | `sleeping` | no agent is busy | `breathe` |
    | `working` | an agent is working | `bob` |
    | `needsYou` | an agent waits for your approval / answer / login (most urgent) | `hop` |
    | `failed` | an agent hit an error | `shake` |
    | `happy` | an agent just finished and you haven't looked yet | `bounce` |
    | `offline` | Rex isn't reachable | `breathe` |

    Each mood is a file name, or `{ "frames": [...], "fps": 6, "motion": "hop" }`:
    - `frames`: 1–24 frames, looped; a GIF expands into its frames.
    - `fps`: 0.5–30, default 6.
    - `motion`: whole-body movement on top of the frames: `none` / `breathe` / `bob` / `hop` / `shake` / `bounce`.

    The pet shows a mood, not a count: how many agents wait is on the light bar and the menu bar icon. Don't draw numbers into the images.

    ## Drawing tips

    - Square viewBox (e.g. `0 0 100 100`) and a transparent background; center the character with its feet on the bottom edge so motions look right.
    - Keep every frame of a mood on the same canvas and change only what moves (blinks, paws, Zz).
    - Make the six moods clearly different even at 80 pt; "needs you" and "failed" deserve a bold symbol or color.
    - The desktop behind may be dark or light: give the character both a light rim and a dark outline.
    - SVG gradients, filters, CSS, text and transforms all work; don't reference external files.
    """

    private static let chinese = """
    # Rex Lights 宠物包

    每个子文件夹是一只宠物，文件夹名就是宠物名，里面放 `pet.json` 和图片（SVG / PNG / GIF / JPG）。
    改了文件，桌面宠物马上更新；被覆盖的旧版本会移到 `_Archive/`。内置宠物（小恐龙、橘猫、萤火虫、小章鱼、小机器人）在隔壁的 `../built-in pets/` 里，只读；复制一份到这里、换个名字，就能改成自己的。「灯团」是代码画的，没有文件。

    ## pet.json

    \(example)

    - `size`：显示边长（pt），32–200，默认 80。图片按正方形区域等比显示。
    - `moods`：至少写一种表情；没写的会借用 `sleeping`（没有就借第一种画了的）的图，但保留自己的动作。

    | 表情 | 什么时候 | 默认动作 |
    | --- | --- | --- |
    | `sleeping` | 没有 agent 在忙 | `breathe` |
    | `working` | 有 agent 在工作 | `bob` |
    | `needsYou` | 有 agent 等你授权 / 回答 / 登录（最要紧） | `hop` |
    | `failed` | 有 agent 出错 | `shake` |
    | `happy` | 有 agent 刚完成、你还没看 | `bounce` |
    | `offline` | 没连上 Rex | `breathe` |

    每种表情写一个文件名，或 `{ "frames": [...], "fps": 6, "motion": "hop" }`：
    - `frames`：1–24 帧，循环播放；GIF 会自动展开成帧。
    - `fps`：0.5–30，默认 6。
    - `motion`：整体动作，叠加在帧动画上，可选 `none` / `breathe` / `bob` / `hop` / `shake` / `bounce`。

    宠物只表现状态，不显示数量：几个 agent 在等你，看灯条和菜单栏图标。图里不要画数字。

    ## 画图建议

    - 正方形 viewBox（如 `0 0 100 100`），透明背景；角色水平居中、脚底贴近底边，动作才自然。
    - 同一表情的各帧画布一致，只改要动的部分（眨眼、爪子、Zz）。
    - 六种表情差异要大，缩到 80pt 也能一眼分清；等你 / 出错最好有醒目的符号或颜色。
    - 桌面背景可能深也可能浅：浅色描边或深色轮廓都要有。
    - SVG 支持渐变、滤镜、CSS、文字、变换；不要引用外部文件。
    """
}
