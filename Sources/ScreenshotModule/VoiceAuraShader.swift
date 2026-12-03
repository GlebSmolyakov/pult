enum VoiceAuraShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct AuraUniforms { float width, height, time, scale, amplitude, frequency, brightness, mode; };
    constant float uSpeed = 1.0, uBlur = 0.2, uShape = 1.0, uBloom = 0.0;
    constant float uSpacing = 0.5, uColorShift = 0.05, uVariance = 0.1, uSmoothing = 1.0;
    constant float3 uColor = float3(31.0, 213.0, 249.0) / 255.0;
    float modGLSL(float x, float y) { return x - y * floor(x / y); }
    vertex float4 auraVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return float4(p * 2.0 - 1.0, 0.0, 1.0);
    }
    constant float TAU = 6.283185;
    float2 randFibo(float2 p) {
      p = fract(p * float2(443.897, 441.423));
      p += dot(p, p.yx + 19.19);
      return fract((p.xx + p.yx) * p.xy);
    }
    float3 Tonemap(float3 x) {
      x *= 4.0;
      return x / (1.0 + x);
    }
    float luma(float3 color) {
      return dot(color, float3(0.299, 0.587, 0.114));
    }
    float3 rgb2hsv(float3 c) {
      float4 K = float4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
      float4 p = mix(float4(c.bg, K.wz), float4(c.gb, K.xy), step(c.b, c.g));
      float4 q = mix(float4(p.xyw, c.r), float4(c.r, p.yzx), step(p.x, c.r));
      float d = q.x - min(q.w, q.y);
      float e = 1.0e-10;
      return float3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
    }
    float3 hsv2rgb(float3 c) {
      float4 K = float4(1.0, 2.0 / 3.0, 1.0 / 3.0, 3.0);
      float3 p = abs(fract(c.xxx + K.xyz) * 6.0 - K.www);
      return c.z * mix(K.xxx, clamp(p - K.xxx, 0.0, 1.0), c.y);
    }
    float sdCircle(float2 st, float r) {
      return length(st) - r;
    }
    float sdLine(float2 p, float r) {
      float halfLen = r * 2.0;
      float2 a = float2(-halfLen, 0.0);
      float2 b = float2(halfLen, 0.0);
      float2 pa = p - a;
      float2 ba = b - a;
      float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
      return length(pa - ba * h);
    }
    float getSdf(float2 st, constant AuraUniforms &u) {
      if(uShape == 1.0) return sdCircle(st, u.scale);
      else if(uShape == 2.0) return sdLine(st, u.scale);
      return sdCircle(st, u.scale);
    }
    float2 turb(float2 pos, float t, float it, constant AuraUniforms &u) {
      float2x2 rotation = float2x2(float2(0.6, -0.25), float2(0.25, 0.9));
      float2x2 layerRotation = float2x2(float2(0.6, -0.8), float2(0.8, 0.6));
      float frequency = mix(2.0, 15.0, u.frequency);
      float amplitude = u.amplitude;
      float frequencyGrowth = 1.4;
      float animTime = t * 0.1 * uSpeed;
      const int LAYERS = 4;
      for(int i = 0; i < LAYERS; i++) {
        float2 rotatedPos = pos * rotation;
        float2 wave = sin(frequency * rotatedPos + float(i) * animTime + it);
        pos += (amplitude / frequency) * rotation[0] * wave;
        rotation = rotation * layerRotation;
        amplitude *= mix(1.0, max(wave.x, wave.y), uVariance);
        frequency *= frequencyGrowth;
      }
      return pos;
    }
    constant float ITERATIONS = 36.0;
    constant float LIGHT_MODE_OPACITY = 1.5;
    constant float LIGHT_MODE_MIN_FADE = 0.5;
    float4 mainImage(float2 fragCoord, constant AuraUniforms &u) {
      float2 uv = fragCoord / float2(u.width, u.height);
      float3 pp = float3(0.0);
      float3 bloom = float3(0.0);
      float t = u.time * 0.5;
      float2 pos = uv - 0.5;
      float2 prevPos = turb(pos, t, 0.0 - 1.0 / ITERATIONS, u);
      float spacing = mix(1.0, TAU, uSpacing);
      for(float i = 1.0; i < ITERATIONS + 1.0; i++) {
        float iter = i / ITERATIONS;
        float2 st = turb(pos, t, iter * spacing, u);
        float d = abs(getSdf(st, u));
        float pd = distance(st, prevPos);
        prevPos = st;
        float dynamicBlur = exp2(pd * 2.0 * 1.4426950408889634) - 1.0;
        float ds = smoothstep(0.0, uBlur * 0.05 + max(dynamicBlur * uSmoothing, 0.001), d);
        float3 color = uColor;
        if(uColorShift > 0.01) {
          float3 hsv = rgb2hsv(color);
          hsv.x = fract(hsv.x + (1.0 - iter) * uColorShift * 0.3);
          color = hsv2rgb(hsv);
        }
        float invd = 1.0 / max(d + dynamicBlur, 0.001);
        pp += (ds - 1.0) * color;
        bloom += clamp(invd, 0.0, 250.0) * color;
      }
      pp *= 1.0 / ITERATIONS;
      float3 color;
      if(u.mode < 0.5) {
        bloom = bloom / (bloom + 2e4);
        color = (-pp + bloom * 3.0 * uBloom) * 1.2;
        color += (randFibo(fragCoord).x - 0.5) / 255.0;
        color = Tonemap(color);
        float alpha = luma(color) * u.brightness;
        return float4(color * u.brightness, alpha);
      }
      else {
        color = -pp;
        color += (randFibo(fragCoord).x - 0.5) / 255.0;
        float brightness = length(color);
        float3 direction = brightness > 0.0 ? color / brightness : color;
        float factor = 2.0;
        float mappedBrightness = (brightness * factor) / (1.0 + brightness * factor);
        color = direction * mappedBrightness;
        float gray = dot(color, float3(0.2, 0.5, 0.1));
        float saturationBoost = 3.0;
        color = mix(float3(gray), color, saturationBoost);
        color = clamp(color, 0.0, 1.0);
        float alpha = mappedBrightness * LIGHT_MODE_OPACITY;
        float fade = mix(LIGHT_MODE_MIN_FADE, 1.0, smoothstep(0.5, 1.0, u.brightness));
        return float4(color * fade, alpha * fade);
      }
      return float4(0.0);
    }
    fragment float4 auraFragment(float4 pixel [[position]], constant AuraUniforms &u [[buffer(0)]]) {
        return mainImage(float2(pixel.x, u.height - pixel.y), u);
    }
    """
}
