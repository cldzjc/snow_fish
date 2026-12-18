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

async function compressVideo(bytes, maxShortEdge, bitrate) {
  if (typeof VideoEncoder === 'undefined' || typeof VideoDecoder === 'undefined') {
    return null;
  }
  const inputBytes = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  const blob = new Blob([inputBytes], { type: 'video/mp4' });

  const input = new Input({ formats: ALL_FORMATS, source: new BlobSource(blob) });
  const output = new Output({
    format: new Mp4OutputFormat({ fastStart: 'in-memory' }),
    target: new BufferTarget(),
  });

  const shortEdgeLimit = clamp(Number(maxShortEdge) || 720, 240, 2160);
  const baseBitrate = clamp(Number(bitrate) || 2000000, 300000, 12000000);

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
      return {
        width: outWidth,
        height: outHeight,
        fit: 'fill',
        codec: 'avc',
        quality: new Quality({ bitrate: targetBitrate }),
      };
    },
    audio: { codec: 'aac' },
  });

  if (!conversion.isValid) {
    return null;
  }

  await conversion.execute();
  const buffer = output.target.buffer;
  if (!buffer) {
    return null;
  }
  return new Uint8Array(buffer);
}

window.__skneoVideoCompressRun = async function (bytes, maxShortEdge, bitrate) {
  try {
    return await compressVideo(bytes, maxShortEdge, bitrate);
  } catch (error) {
    console.warn('skneo video compress failed:', error);
    return null;
  }
};
