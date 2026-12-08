/**
 * Where an uploaded file lands, decided by its name alone.
 *
 * Split out of Classifier so the mapping can be tested without a filesystem: the
 * upload path moves a file the moment it decides its bucket, and a missing
 * extension sends a perfectly good file to Others, which is the kind of quiet
 * misfiling nobody notices until they look for it.
 *
 * No platform imports.
 */

/** Bucket directories created at the FTP root, in listing order. */
export const BUCKETS: string[] = ['Images', 'Videos', 'Audio', 'Documents', 'Archives', 'Others'];

const IMAGE_EXT: string[] = ['jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp', 'heic', 'heif', 'tif', 'tiff', 'svg', 'ico',
  'raw', 'dng'];
const VIDEO_EXT: string[] = ['mp4', 'mov', 'm4v', 'mkv', 'avi', 'wmv', 'flv', 'webm', '3gp', 'ts', 'mpg', 'mpeg',
  'rmvb'];
const AUDIO_EXT: string[] = ['mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a', 'amr', 'ape', 'wma', 'opus', 'mid', 'midi'];
const DOC_EXT: string[] = ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'md', 'csv', 'json', 'xml',
  'html', 'htm', 'rtf', 'epub', 'log', 'ini', 'yaml', 'yml'];
const ARCHIVE_EXT: string[] = ['zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'apk', 'hap', 'jar', 'iso', 'cab'];

/** Lower-case extension without the dot; '' when there is none. */
export function extensionOfName(name: string): string {
  const dot: number = name.lastIndexOf('.');
  if (dot <= 0 || dot === name.length - 1) {
    return '';
  }
  return name.substring(dot + 1).toLowerCase();
}

/** Bucket for an extension, or '' when the name says nothing useful. */
export function bucketOfExtension(ext: string): string {
  if (ext.length === 0) {
    return '';
  }
  if (IMAGE_EXT.indexOf(ext) >= 0) {
    return 'Images';
  }
  if (VIDEO_EXT.indexOf(ext) >= 0) {
    return 'Videos';
  }
  if (AUDIO_EXT.indexOf(ext) >= 0) {
    return 'Audio';
  }
  if (DOC_EXT.indexOf(ext) >= 0) {
    return 'Documents';
  }
  if (ARCHIVE_EXT.indexOf(ext) >= 0) {
    return 'Archives';
  }
  return '';
}

/** Convenience: the bucket a name belongs to, without a filesystem. */
export function bucketOfName(name: string): string {
  return bucketOfExtension(extensionOfName(name));
}
