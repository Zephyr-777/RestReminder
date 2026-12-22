import Cocoa
import Metal
import QuartzCore

// MARK: - 4K 原生实时 Metal 呼吸引擎
//
// 替代 1080p 静态 MP4：直接在 GPU 上以屏幕原生分辨率（4K/Retina 60fps）实时绘制。
// 特点：
//   1. 与当前护眼主题完全联动（极光青 / 林间苔绿 / 琥珀暖夜 / 暮色星蓝）
//   2. 与所选呼吸节律精确同步（5.5s 共振 / 4-4-4-4 盒式 / 4-7-8 舒缓）
//   3. 包含 12 瓣柔和绽放莲华 + 白心发光核 + 环境星雾 + 24 颗游动星尘 + 无色带抖动
//   4. 若设备不支持 Metal，初始化返回 nil，调用方无缝回退到 rest-loop.mp4。

private struct BreathUniforms {
    var resolution: SIMD2<Float>
    var time: Float
    var expansion: Float
    var bgInner: SIMD4<Float>
    var bgOuter: SIMD4<Float>
    var accent: SIMD4<Float>
    var secondary: SIMD4<Float>
}

private let breathMetalShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct BreathUniforms {
    float2 resolution;
    float time;
    float expansion;
    float4 bgInner;
    float4 bgOuter;
    float4 accent;
    float4 secondary;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut breathVertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    VertexOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = pos[vid] * 0.5 + 0.5;
    return out;
}

static inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static inline float softGauss(float t, float k) {
    if (t >= 1.0) return 0.0;
    float tail = exp(-k * k);
    return (exp(-t * t * k * k) - tail) / (1.0 - tail);
}

fragment float4 breathFragment(VertexOut in [[stage_in]],
                               constant BreathUniforms& u [[buffer(0)]]) {
    float2 res = max(u.resolution, float2(1.0));
    float2 px = in.position.xy;
    float minDim = min(res.x, res.y);

    // 坐标系：y 向下，中心在 (0.5, 0.415) 对齐视觉锚点
    float2 bgCenter = float2(0.5 * res.x, 0.48 * res.y);
    float bgMaxR = length(res) * 0.62;
    float bt = clamp(length(px - bgCenter) / bgMaxR, 0.0, 1.0);
    float bs = bt * bt * (3.0 - 2.0 * bt);
    float3 col = mix(u.bgInner.rgb, u.bgOuter.rgb, bs);

    float2 center = float2(0.5 * res.x, 0.415 * res.y);
    float2 p = (px - center) / minDim;
    float dist = length(p);

    float w = clamp(u.expansion, 0.0, 1.0);
    float t = u.time;

    // 1. 极淡环境星雾波纹（secondary 色调，营造纵深呼吸空间）
    float angle = atan2(p.y, p.x);
    float wave = 0.5 + 0.5 * sin(angle * 3.0 + t * 0.22 + dist * 4.5);
    float nebulaR = 0.48 + 0.14 * w;
    float aNebula = (0.045 + 0.055 * w) * softGauss(dist / nebulaR, 1.25) * (0.65 + 0.35 * wave);

    // 2. 核心光球
    float rCore = 0.165 + 0.155 * w;
    float aCore = (0.42 + 0.42 * w) * softGauss(dist / rCore, 1.92);

    // 3. 外层氛围辉光
    float rHalo = rCore * (2.15 - 0.25 * w);
    float aHalo = (0.055 + 0.055 * w) * softGauss(dist / rHalo, 0.98);

    // 4. 呼吸光环（纤细发光圆环，直接传达吸/呼节奏边界）
    float ringR = 0.115 + 0.125 * w;
    float ringWidth = 0.0085 + 0.004 * w;
    float ringDist = abs(dist - ringR);
    float aRing = (0.14 + 0.18 * w) * exp(-(ringDist * ringDist) / (ringWidth * ringWidth));

    // 5. 12 瓣柔和绽放花瓣（径向拉长椭圆 + 缓慢公转）
    const int N_PETAL = 12;
    float rPetal = rCore * (0.72 + 0.24 * w);
    float sPetal = rCore * (0.35 + 0.17 * w);
    float arP = sPetal;
    float atP = sPetal * 0.72;
    float aPetalBase = 0.052 + 0.088 * w;
    float spin = t * (6.2831853 / (12.0 * 18.0));

    float aPetal = 0.0;
    for (int k = 0; k < N_PETAL; k++) {
        float fk = float(k);
        float a = fk * (6.2831853 / float(N_PETAL)) + spin;
        float ca = cos(a);
        float sa = sin(a);
        float relR = 0.95 + 0.10 * sin(fk * 2.39996);
        float szJ = 0.92 + 0.16 * cos(fk * 1.61803);
        float2 pc = float2(ca, sa) * (rPetal * relR);
        float2 dp = p - pc;
        float ar = (dp.x * ca + dp.y * sa) / (arP * szJ);
        float at = (-dp.x * sa + dp.y * ca) / (atP * szJ);
        float q = ar * ar + at * at;
        if (q < 1.0) {
            aPetal += aPetalBase * softGauss(sqrt(q), 1.05);
        }
    }
    aPetal = min(aPetal, 0.95);

    // 6. 24 颗游动星尘（稀疏清晰的光粒）
    const int N_DUST = 24;
    float aDustBase = 0.44 + 0.42 * w;
    float aDust = 0.0;
    for (int k = 0; k < N_DUST; k++) {
        float fk = float(k);
        float h1 = fract(sin(fk * 127.1 + 311.7) * 43758.5453);
        float h2 = fract(sin(fk * 269.5 + 183.3) * 43758.5453);
        float h3 = fract(sin(fk * 419.2 + 371.9) * 43758.5453);
        float baseR = (0.26 + h1 * 1.42) * rCore;
        float ang = h2 * 6.2831853 + t * (0.04 + 0.03 * h3) * ((k % 2 == 0) ? 1.0 : -1.0);
        float orbit = (0.006 + h3 * 0.015);
        float ph = h1 * 6.2831853 + t * 0.42;
        float2 dc = float2(cos(ang), sin(ang)) * baseR + float2(cos(ph), sin(ph)) * orbit;
        float sz = 0.0055 + h2 * 0.0075;
        float dd = length(p - dc);
        if (dd < sz) {
            float twinkle = 0.72 + 0.28 * sin(t * (1.2 + h3 * 1.6) + fk);
            aDust += aDustBase * (0.55 + 0.75 * h3) * twinkle * softGauss(dd / sz, 2.15);
        }
    }
    aDust = min(aDust, 1.0);

    // 分层合成
    col = mix(col, u.secondary.rgb, aNebula);

    float lumAlpha = 1.0 - (1.0 - aCore) * (1.0 - aHalo) * (1.0 - aPetal) * (1.0 - aRing) * (1.0 - aDust);

    // 白心发光核：高能量区向温润白光过渡，避免平淡色雾
    float3 glowCol = mix(u.accent.rgb, u.secondary.rgb, clamp(dist * 1.4, 0.0, 0.45));
    if (lumAlpha > 0.52) {
        float wh = clamp((lumAlpha - 0.52) / 0.48, 0.0, 1.0) * 0.66;
        glowCol = mix(glowCol, float3(1.0, 0.99, 0.97), wh);
    }

    col = mix(col, glowCol, lumAlpha);

    // 微弱抖动消除 8-bit 径向渐变色带
    float dither = (hash21(px + fract(t) * 97.0) - 0.5) / 255.0;
    col = clamp(col + dither, 0.0, 1.0);

    return float4(col, 1.0);
}
"""

final class BreathMetalView: NSView {

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let metalLayer: CAMetalLayer

    private var renderTimer: Timer?
    private var startTime: CFTimeInterval = CACurrentMediaTime()
    private var isPaused = false

    var theme: RestTheme
    var pattern: BreathingPattern
    var onBreathSample: ((BreathSample) -> Void)?

    private var lastReportedTitle: String = ""
    private var lastReportedLeft: Int = -1

    init?(frame: NSRect, theme: RestTheme, pattern: BreathingPattern) {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: breathMetalShaderSource, options: nil),
              let vFunc = library.makeFunction(name: "breathVertex"),
              let fFunc = library.makeFunction(name: "breathFragment") else {
            return nil
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vFunc
        desc.fragmentFunction = fFunc
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm

        guard let pipeline = try? dev.makeRenderPipelineState(descriptor: desc) else {
            return nil
        }

        let mLayer = CAMetalLayer()
        mLayer.device = dev
        mLayer.pixelFormat = .bgra8Unorm
        mLayer.framebufferOnly = true
        mLayer.isOpaque = true

        self.device = dev
        self.commandQueue = queue
        self.pipelineState = pipeline
        self.metalLayer = mLayer
        self.theme = theme
        self.pattern = pattern

        super.init(frame: frame)

        wantsLayer = true
        layer = mLayer
        updateDrawableSize()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        let w = max(1.0, bounds.width * scale)
        let h = max(1.0, bounds.height * scale)
        metalLayer.drawableSize = CGSize(width: w, height: h)
    }

    func start() {
        startTime = CACurrentMediaTime()
        isPaused = false
        renderTimer?.invalidate()
        renderFrame()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.renderFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        renderTimer = timer
    }

    func stop() {
        isPaused = true
        renderTimer?.invalidate()
        renderTimer = nil
    }

    deinit {
        stop()
    }

    private func renderFrame() {
        guard !isPaused else { return }
        let elapsed = CACurrentMediaTime() - startTime
        let sample = pattern.evaluate(at: elapsed)

        if sample.phaseTitle != lastReportedTitle || sample.phaseSecondsLeft != lastReportedLeft {
            lastReportedTitle = sample.phaseTitle
            lastReportedLeft = sample.phaseSecondsLeft
            onBreathSample?(sample)
        }

        autoreleasepool {
            guard let drawable = metalLayer.nextDrawable(),
                  let cmdBuf = commandQueue.makeCommandBuffer() else { return }

            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = drawable.texture
            passDesc.colorAttachments[0].loadAction = .dontCare
            passDesc.colorAttachments[0].storeAction = .store

            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: passDesc) else { return }

            let sz = metalLayer.drawableSize
            var uniforms = BreathUniforms(
                resolution: SIMD2<Float>(Float(sz.width), Float(sz.height)),
                time: Float(elapsed),
                expansion: Float(sample.expansion),
                bgInner: SIMD4<Float>(theme.bgInner.simd3, 1.0),
                bgOuter: SIMD4<Float>(theme.bgOuter.simd3, 1.0),
                accent: SIMD4<Float>(theme.accent.simd3, 1.0),
                secondary: SIMD4<Float>(theme.secondaryAccent.simd3, 1.0)
            )

            enc.setRenderPipelineState(pipelineState)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<BreathUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()

            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
    }
}
