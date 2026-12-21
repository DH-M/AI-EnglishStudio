# Sam 的离线示范声轨（P4.0 评审资产）

**这是合成参考声，不是真人录音，不是语音识别。** Sam 全课使用同一位美式英语声线；合成在制作时完成，预览只播放本地 AAC，不启动 Piper、不请求麦克风、不连 TTS 服务。学习者说了什么、说得是否正确，不由这些音频判断。

## 清单与试听依据

- `voice-lines.json`：逐句列出稳定文件 ID、精确文本、对应脚本节点；同一句跨节点共用同一素材。包括 S01 引导、物品和扩展、S04 误点反馈、S05 放置、S06 词句、S07 双人对话、S08 互换角色和有意/无意道谢、S09 换房、S10 现实表达。S11 没有预录的能力评语。
- `audio-index.json`：每条精确映射台词的源、字节数、SHA-256、完整解码时长及电平。所有条目共用顶层的 Sam/en-US、声线、许可和语速字段。条目 ID 即逻辑文件 ID；传输形式是 `../audio.js` 内嵌 M4A 数据，不额外分发独立音频文件。
- **正常版**是预制声轨（1.0×）；慢速用同一声轨的播放器速率（0.8×），不是另一位说话人。设备不支持或播放被拦截时，交互应明确提示失败，允许重试、选字幕或跳过，不把失败计为“已完整听到”。语音示范不能泄露未请求的回答。
- **工程复核**：全量将每条 AAC-LC 解码为单声道 PCM，验证字节数 / SHA-256、非静音、无满刻度削波、时长、同一台词唯一映射；原 P3 的两段原文件亦按其原 manifest 哈希核验。`--verify-only` 可复现，不需要 Piper 或联网。上述是技术检查，**不是成人学习者、美国母语者听感或 iPhone 扬声器验收**。
- **真机试听待审**：关 Wi-Fi、开飞行模式，重听 “Hi! Come in.”、“Put the book on the desk.”、“Where’s my cup?” 和角色互换后的 “It’s on the desk.”；确认自然度、句尾不被截断、音量连续，正常/慢速都能听清 cup/book/desk。快速从桌子点到书验证旧语音停止。若不合适，记台词 ID 和听感，不发个人录音。正式用声/分音音标示范后续再审。

## 来源、许可与界线

1. 台词来自项目提供的 **07A My Room 第一课完整教学脚本**（用到的变体依旧只描述已见物品或已确认的位置）。不包含教材录音、不取用系统商用语音、第三方影视对白或个人样音。
2. 复用 P3 制作路线：[P3 内容和来源记录](../../../docs/dev/P3-CONTENT.md)。固定 [Piper Windows 2023.11.14-2](https://github.com/rhasspy/piper/releases/tag/2023.11.14-2)；[en_US-ljspeech-high v1.0.0 模型卡](https://huggingface.co/rhasspy/piper-voices/blob/v1.0.0/en/en_US/ljspeech/high/MODEL_CARD)。本机模型、配置、上游压缩包、解包运行时按固定 SHA 及原始字节核验。
3. 原模型使用 [LJ Speech 数据集](https://keithito.com/LJ-Speech-Dataset/)。其发布者将源录音/数据集列为美国公有领域；[维护方的来源核查](https://github.com/OHF-Voice/piper1-gpl/blob/main/docs/COMMERCIAL_USE.md#voices-trained-from-scratch)可对应到该声线。本记录不把美国公有领域扩大为全球商用授权，不让原朗读者代表本软件背书。此次只分发这些合成片段；未打包模型、训练集、Piper/FFmpeg 二进制或任一用户录音。正式公开发行时复核权利。
4. `cup` 和 `I see a cup.` 两条逐字匹配时直接使用 P3 已核验 AAC，不把“cup”错配成“A cup.”。其他句子在同一台机器用相同模型重新制作。未制作可信的独立音素或口型演示；/ʊ/、/ʌ/ 等只作可选文字，不把 IPA 字符交普通 TTS。示范之后说过不等于已掌握。

## 本地复核

预览者无需运行任何脚本。制作人员在安装了 Python 3、带 AAC 解码器的 FFmpeg 的电脑上，执行：

```
python render.py --ffmpeg <ffmpeg路径> --verify-only
```

重制另需完成来源核验的原版 Piper 包、解包目录、模型与配置（通过 `--piper-root` 明确提供）；脚本不联网。渲染可能因机器及生成随机性不产生相同字节；发布以当次审核的 `audio-index.json` 为准。不为正常预览重制，不覆盖原课程文件。
