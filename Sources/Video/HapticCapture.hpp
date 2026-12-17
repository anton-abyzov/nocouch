#pragma once

#include <array>
#include <cstdint>
#include <cstdio>
#include <span>
#include <string>

namespace video {

/// Records the console's raw haptic signal to a WAV file, for diagnostics: two 16-bit channels at the stream's
/// 3 kHz, with silence written for the gaps the console sends nothing in, so the file keeps real time and lines
/// up with the log's timestamps from the moment it opened.
class HapticCapture {
 public:
  static constexpr std::uint32_t rate = 3000;
  static constexpr std::uint32_t channels = 2;
  static constexpr std::uint32_t frame_bytes = channels * sizeof(std::int16_t);

  HapticCapture() = default;
  HapticCapture(const HapticCapture&) = delete;
  auto operator=(const HapticCapture&) -> HapticCapture& = delete;
  ~HapticCapture() { close(); }

  /// Starts a file at a path, replacing any capture already open.
  ///
  /// @return Whether the file opened.
  auto open(const std::string& path, std::uint64_t now_ns) -> bool {
    close();
    file_ = std::fopen(path.c_str(), "wb");
    if (!file_) {
      return false;
    }
    write_header(0);
    start_ns_ = now_ns;
    frames_ = 0;
    return true;
  }

  /// Whether a file is open.
  [[nodiscard]] auto active() const noexcept -> bool { return file_ != nullptr; }

  /// Appends a block of interleaved 16-bit stereo samples, after silence for any gap since the last block.
  void write(std::span<const std::uint8_t> pcm, std::uint64_t now_ns) {
    if (!file_ || pcm.size() % frame_bytes != 0) {
      return;
    }
    const auto block_frames = pcm.size() / frame_bytes;
    const auto elapsed = (now_ns - start_ns_) * rate / 1'000'000'000ULL;
    // A block arrives once it is whole, so its first frame belongs a block's length before now
    if (elapsed > frames_ + 2 * block_frames) {
      static constexpr std::array<std::uint8_t, 256> silence{};
      auto missing = (elapsed - block_frames - frames_) * frame_bytes;
      while (missing > 0) {
        const auto chunk = std::min<std::uint64_t>(missing, silence.size());
        std::fwrite(silence.data(), 1, chunk, file_);
        missing -= chunk;
      }
      frames_ = elapsed - block_frames;
    }
    std::fwrite(pcm.data(), 1, pcm.size(), file_);
    frames_ += block_frames;
  }

  /// Finishes the file's header and closes it.
  void close() {
    if (!file_) {
      return;
    }
    std::fseek(file_, 0, SEEK_SET);
    write_header(static_cast<std::uint32_t>(frames_ * frame_bytes));
    std::fclose(file_);
    file_ = nullptr;
  }

 private:
  void put32(std::uint32_t value) {
    const std::array<std::uint8_t, 4> bytes{
        static_cast<std::uint8_t>(value), static_cast<std::uint8_t>(value >> 8),
        static_cast<std::uint8_t>(value >> 16), static_cast<std::uint8_t>(value >> 24)};
    std::fwrite(bytes.data(), 1, bytes.size(), file_);
  }

  void put16(std::uint16_t value) {
    const std::array<std::uint8_t, 2> bytes{static_cast<std::uint8_t>(value),
                                            static_cast<std::uint8_t>(value >> 8)};
    std::fwrite(bytes.data(), 1, bytes.size(), file_);
  }

  void write_header(std::uint32_t data_bytes) {
    std::fwrite("RIFF", 1, 4, file_);
    put32(36 + data_bytes);
    std::fwrite("WAVEfmt ", 1, 8, file_);
    put32(16);
    put16(1);
    put16(channels);
    put32(rate);
    put32(rate * frame_bytes);
    put16(frame_bytes);
    put16(16);
    std::fwrite("data", 1, 4, file_);
    put32(data_bytes);
  }

  std::FILE* file_{};
  std::uint64_t start_ns_{};
  std::uint64_t frames_{};
};

}  // namespace video
