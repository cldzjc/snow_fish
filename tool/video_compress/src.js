import {
  ALL_FORMATS,
  BlobSource,
  BufferTarget,
  Conversion,
  Input,
  Mp4OutputFormat,
  Output,
  Quality,
} from 'mediabunny';

function clamp(value, min, max) {
  return Math.min(max, Math.max(min, value));
}

function makeInput(bytes) {
  return new Input({
    formats: ALL_FORMATS,
    source: new BlobSource(new Blob([bytes], { type: 'video/mp4' })),
  });
}

// 主路径：压成 720p 的 H.264 MP4（需要 WebCodecs 解码 + 编码）。
async function tryTranscode(bytes, maxShortEdge, bitrate) {
  if (typeof VideoEncoder === 'undefined' || typeof VideoDecoder === 'undefined') {
    return null;
  }
  try {
    const input = makeInput(bytes);
    const output = new Output({
      format: new Mp4OutputFormat({ fastStart: 'in-memory' }),
      target: new BufferTarget(),
    });

    const shortEdgeLimit = clamp(Number(maxShortEdge) || 720, 240, 2160);
    const baseBitrate = clamp(Number(bitrate) || 2000000, 300000, 12000000);
    let outDims = null;

    const conversion = await Conversion.init({
      input,
      output,
      tracks: 'primary',
      video: async (track) => {
        const width = await track.getDisplayWidth();
        const height = await track.getDisplayHeight();
        if (!width || !height) {
          return { forceTranscode: false };
        }
        const shortEdge = Math.min(width, height);
        const scale = Math.min(1, shortEdgeLimit / shortEdge);
        const outWidth = Math.max(2, Math.round((width * scale) / 2) * 2);
        const outHeight = Math.max(2, Math.round((height * scale) / 2) * 2);
        const outShortEdge = Math.min(outWidth, outHeight);
        const areaFactor = clamp((outShortEdge / shortEdgeLimit) ** 2, 0.2, 1);
        const targetBitrate = Math.max(400000, Math.round(baseBitrate * areaFactor));
        outDims = { width: outWidth, height: outHeight };
        return {
          width: outWidth,
          height: outHeight,
          fit: 'fill',
          frameRate: 30,
          codec: 'avc',
          quality: new Quality({ bitrate: targetBitrate }),
        };
      },
      audio: { codec: 'aac' },
    });

    if (!conversion.isValid) return null;
    await conversion.execute();
    const buffer = output.target.buffer;
    if (!buffer) return null;
    return {
      bytes: new Uint8Array(buffer),
      width: outDims ? outDims.width : null,
      height: outDims ? outDims.height : null,
    };
  } catch (error) {
    console.warn('skneo video transcode failed:', error);
    return null;
  }
}

// 兜底：转码做不了（浏览器不支持 WebCodecs，或解码不了源视频）时，
// 如果视频本身就是 H.264，只把容器（比如 MOV）换成 MP4，不重新编码。
// 音频如果是 AAC 一起搬，否则丢掉（总比完全播不了强）。
async function tryRemuxToMp4(bytes) {
  try {
    const input = makeInput(bytes);
    const videoTrack = await input.getPrimaryVideoTrack();
    if (!videoTrack) return null;
    const videoCodec = await videoTrack.getCodec();
    if (videoCodec !== 'avc') return null;
    const displayWidth = await videoTrack.getDisplayWidth();
    const displayHeight = await videoTrack.getDisplayHeight();

    const audioTrack = await input.getPrimaryAudioTrack();
    const audioCodec = audioTrack ? await audioTrack.getCodec() : null;

    const output = new Output({
      format: new Mp4OutputFormat({ fastStart: 'in-memory' }),
      target: new BufferTarget(),
    });

    const conversion = await Conversion.init({
      input,
      output,
      tracks: 'primary',
      copy: { mode: 'forced' },
      audio: audioCodec === 'aac' ? {} : { discard: true },
    });
    if (!conversion.isValid) return null;
    await conversion.execute();
    const buffer = output.target.buffer;
    if (!buffer) return null;
    return {
      bytes: new Uint8Array(buffer),
      width: displayWidth || null,
      height: displayHeight || null,
    };
  } catch (error) {
    console.warn('skneo video remux failed:', error);
    return null;
  }
}

async function compressVideo(bytes, maxShortEdge, bitrate) {
  const inputBytes = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  const transcoded = await tryTranscode(inputBytes, maxShortEdge, bitrate);
  if (transcoded) return transcoded;
  return await tryRemuxToMp4(inputBytes);
}

// 返回 { bytes, width, height } 或 null；宽高会随 media.metadata 存库，
// 信息流里视频卡片一开始就能按真实比例占位，不用等封面图或播放器。
window.__skneoVideoCompressRun = async function (bytes, maxShortEdge, bitrate) {
  try {
    return await compressVideo(bytes, maxShortEdge, bitrate);
  } catch (error) {
    console.warn('skneo video compress failed:', error);
    return null;
  }
};
