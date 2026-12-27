# CourseVoice12：双窗口契约 v1 与能力核对（2026-12-27）

本次仅延伸真实课程 course-ai 宿主。语音不是另一套模型、录音库或评分。窗口一拥有 App 宿主、页面位置、引用租约、课音/录音协调、呈现、原生工程与统一打包；窗口二独占此包、包测试和具名库存。主机必须持有**同一个** CourseVoice12(runtime:)；收起/展开/放大只改布局，非结束，不调用 engine.collapse()。UI 切到文字调用 switchToText 后通过 sendText 发送。结束/退出语句只经 end，一次最多一次原模型提炼，原有独立同意不改变。

| 能力 | 实际路径与保守条件 | 不能据此声称 |
|---|---|---|
| 前台临时麦克风 | iOS 17+，用户点开启且此学习场景、模型和发送同意仍有效才检查设备；Speech 和 Microphone 分别要系统授权。AVAudioEngine 临时 PCM 仅交给本机 Speech，无音频文件。 | 用户已授予、任何设备可录、降噪能辨认谁在问。 |
| 本机听写 | 显式语言 zh-CN 或 en-US；每次启动用 SFSpeechRecognizer 的 supportsOnDeviceRecognition、isAvailable 和授权检查；每个 request 强制 requiresOnDeviceRecognition。没有对应本地模型、拒权或初始化失败：保留文字，无服务端回退。 | 有 DeepSeek 文本 key 等于有语音 API；混合语句完美识别；iPhone 12 必然有已下载的语种。 |
| 停顿与最终稿 | 只在收到可读且置信条件通过的系统最终文本、有输入活动、同一前台轮次与同意仍合法时发。系统提前给 final 时继续下一本地音频段以等待思考；“我说完了”提前确认。超时/故障/低置信度不自动发，显示可编辑文本或重说。停顿默认 5 秒、可调 2～20 秒为待实机调校的初值。 | 说话者鉴别、回声消除、全双工插话、固定阈值已真机验证。 |
| 文字模型 | 听写最终文本与用户可预览/撤回的可见引用走原 engine.send；实际网络、锁定配置、额度与流终止沿用原始文本适配器。受限题不能发自由语音提问。 | 可直接将音频交给 DeepSeek，或无同意进行真实测试。 |
| 回复播报 | 只对同一 request 的已完成回复，选本机可枚举匹配语言 Apple 声音，AVSpeechSynthesizer 实际 didStart / didFinish 决定状态；无音色回文字。文字模式朗读默认关闭。捕获与播报互斥。 | 模拟器证明真机音质、蓝牙路由、插话和电量。 |
| 课程/系统中断 | 同一轮在开课音/准备录音**前**同步 setCourseAudio(true) / setRecordingBusy(true)，结束时传 false；双方 blocker 不互相解除。到后台/锁屏 setForeground(false)，回前台传 true 后仍需显式 resumeVoice。来电/换路由 interrupt，撤销捕获/请求/播报、丢弃迟到回调。 | 后台监听、自动恢复外部中断、监听课程录音、向模型上传音频。 |

接线：contextWillChange 撤销旧轮后，宿主使该旧租约失效；经 runtime.pageChanged/openCourse/openCard 和当前可见引用/来源校验获取新租约。学习位置只供本地显示；发送范围变化时宿主撤回旧发送许可、请求用户重新同意，contextDidChange 只在前台、合法同意及同一绑定成立时恢复已启用的语音。在没有会话或有效引用时不降级成独立自由聊天。引用移除不能偷偷重新附加。系统权限被拒可切回文字；讨论退出口令、请求翻译口令不误退，“等一下”本地暂停并等待显式继续，含糊指令留在本地确认。终止后无唤醒词监听，也不继续录音等待提炼。

官方能力依据：
- [Apple Speech：端侧支持](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition)；[强制端侧请求](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)；[识别器与语言](https://developer.apple.com/documentation/speech/sfspeechrecognizer)。
- [麦克风权限与 AVAudioApplication](https://developer.apple.com/documentation/avfaudio/avaudioapplication)；[Speech 授权](https://developer.apple.com/documentation/speech/sfspeechrecognizer/requestauthorization%28_%3A%29)。
- [本地 PCM 输入](https://developer.apple.com/documentation/speech/sfspeechaudiobufferrecognitionrequest)；[最终结果](https://developer.apple.com/documentation/speech/sfspeechrecognitionresult/isfinal)；[分段置信度](https://developer.apple.com/documentation/speech/sftranscriptionsegment/confidence)。
- [播报委托](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizerdelegate)；[音频会话](https://developer.apple.com/documentation/avfaudio/avaudiosession)。

未读个人密钥/录音/数据库，未主动申请设备许可，未使用真实付费请求。实际识别质量、小声/停顿、系统提示、耳机/蓝牙、来电及 iPhone 12 音频恢复必须单独由机主验收。
