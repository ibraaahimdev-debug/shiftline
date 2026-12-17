// U.are.U C API adapter. The HID runtime is installed separately.
#include <windows.h>
#include <wincrypt.h>

#include <algorithm>
#include <climits>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <vector>

namespace {
using Byte = unsigned char;
using UInt = unsigned int;
using Handle = void*;

constexpr UInt kImageFormat = 0x001b0401;
constexpr UInt kTemplateFormat = 0x001b0001;
constexpr int kMoreData = 0x05ba000d;
constexpr UInt kMaxTemplate = 4096;

struct ReaderInfo {
  UInt size;
  char name[1024];
  char description[3][128];
  unsigned short vendor;
  unsigned short product;
  UInt hardware_version[3];
  UInt firmware_version[3];
  unsigned short usb_revision;
  UInt modality;
  UInt technology;
};

struct CaptureParameters {
  UInt size, format, processing, resolution;
};

struct ImageInfo {
  UInt size, width, height, resolution, bits_per_pixel;
};

struct CaptureResult {
  UInt size;
  int success;
  UInt quality, score;
  ImageInfo image;
};

static_assert(sizeof(ReaderInfo) == 1452);
static_assert(sizeof(CaptureResult) == 36);

class Library {
 public:
  explicit Library(const wchar_t* name)
      : handle_(LoadLibraryExW(name, nullptr, LOAD_LIBRARY_SEARCH_APPLICATION_DIR |
                                                 LOAD_LIBRARY_SEARCH_SYSTEM32 |
                                                 LOAD_LIBRARY_SEARCH_USER_DIRS)) {}
  ~Library() { if (handle_) FreeLibrary(handle_); }

  template <typename Function>
  Function get(const char* name) const {
    if (!handle_) return nullptr;
    const FARPROC address = GetProcAddress(handle_, name);
    Function result = nullptr;
    static_assert(sizeof(result) == sizeof(address));
    std::memcpy(&result, &address, sizeof(result));
    return result;
  }

 private:
  HMODULE handle_;
};

using NoArgs = int (WINAPI*)();
using Query = int (WINAPI*)(UInt*, ReaderInfo*);
using Open = int (WINAPI*)(char*, Handle*);
using Close = int (WINAPI*)(Handle);
using Capture = int (WINAPI*)(Handle, CaptureParameters*, UInt, CaptureResult*, UInt*, Byte*);
using Extract = int (WINAPI*)(UInt, const Byte*, UInt, UInt, Byte*, UInt*);
using Start = int (WINAPI*)(UInt);
using Add = int (WINAPI*)(UInt, Byte*, UInt, UInt);
using Create = int (WINAPI*)(Byte*, UInt*);
using Compare = int (WINAPI*)(UInt, Byte*, UInt, UInt, UInt, Byte*, UInt, UInt, UInt*);

std::mutex sdk_mutex;

struct CaptureSession {
  NoArgs exit;
  Close close;
  Handle reader = nullptr;
  ~CaptureSession() {
    if (reader) close(reader);
    exit();
  }
};

struct EnrollmentSession {
  NoArgs finish;
  ~EnrollmentSession() { finish(); }
};

struct SecureBuffer {
  explicit SecureBuffer(size_t size) : bytes(size) {}
  ~SecureBuffer() { SecureZeroMemory(bytes.data(), bytes.size()); }
  std::vector<Byte> bytes;
};

int CaptureFingerprint(Byte* output, UInt capacity, UInt timeout) {
  Library driver(L"dpfpdd.dll");
  Library engine(L"dpfj.dll");
  const auto init = driver.get<NoArgs>("dpfpdd_init");
  const auto exit = driver.get<NoArgs>("dpfpdd_exit");
  const auto query = driver.get<Query>("dpfpdd_query_devices");
  const auto open = driver.get<Open>("dpfpdd_open");
  const auto close = driver.get<Close>("dpfpdd_close");
  const auto capture = driver.get<Capture>("dpfpdd_capture");
  const auto extract = engine.get<Extract>("dpfj_create_fmd_from_fid");
  if (!init || !exit || !query || !open || !close || !capture || !extract) return -1;
  if (init() != 0) return -2;

  CaptureSession session{exit, close};
  UInt count = 0;
  const int enumeration = query(&count, nullptr);
  if (enumeration != 0 && enumeration != kMoreData) return -2;
  if (count == 0) return -3;
  if (count > 32) return -4;
  std::vector<ReaderInfo> readers(count);
  for (auto& reader : readers) reader.size = sizeof(ReaderInfo);
  if (query(&count, readers.data()) != 0) return -2;
  if (count == 0) return -3;
  if (count != 1) return -4;
  if (open(readers.front().name, &session.reader) != 0 || !session.reader) return -5;
  if (timeout == 0) return 0;

  CaptureParameters parameters{sizeof(CaptureParameters), kImageFormat, 0, 500};
  CaptureResult result{};
  result.size = sizeof(CaptureResult);
  result.image.size = sizeof(ImageInfo);
  SecureBuffer image(1024 * 1024);
  UInt image_size = static_cast<UInt>(image.bytes.size());
  if (capture(session.reader, &parameters, timeout, &result, &image_size,
              image.bytes.data()) != 0) return -6;
  if (!result.success) return result.quality == 1 ? -7 : -8;
  if (image_size == 0 || image_size > image.bytes.size()) return -8;
  UInt written = capacity;
  if (extract(kImageFormat, image.bytes.data(), image_size, kTemplateFormat, output,
              &written) != 0 || written == 0 || written > capacity) return -8;
  return static_cast<int>(written);
}

int EnrollFingerprint(Byte* samples, UInt length, Byte* output, UInt capacity) {
  Library engine(L"dpfj.dll");
  const auto start = engine.get<Start>("dpfj_start_enrollment");
  const auto add = engine.get<Add>("dpfj_add_to_enrollment");
  const auto create = engine.get<Create>("dpfj_create_enrollment_fmd");
  const auto finish = engine.get<NoArgs>("dpfj_finish_enrollment");
  if (!start || !add || !create || !finish) return -1;
  if (start(kTemplateFormat) != 0) return -9;

  EnrollmentSession session{finish};
  UInt offset = 0;
  while (offset < length) {
    if (length - offset < sizeof(UInt)) return -9;
    UInt size = 0;
    std::memcpy(&size, samples + offset, sizeof(size));
    offset += sizeof(size);
    if (size == 0 || size > length - offset || size > kMaxTemplate) return -9;
    const int status = add(kTemplateFormat, samples + offset, size, 0);
    offset += size;
    if (status == kMoreData) continue;
    if (status != 0) return -9;

    SecureBuffer features(kMaxTemplate);
    UInt written = kMaxTemplate;
    if (create(features.bytes.data(), &written) != 0 ||
        written == 0 || written > features.bytes.size()) return -9;

    DATA_BLOB plaintext{written, features.bytes.data()};
    DATA_BLOB encrypted{};
    if (!CryptProtectData(&plaintext, L"Shiftline fingerprint", nullptr,
                          nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &encrypted)) return -10;
    const DWORD size_encrypted = encrypted.cbData;
    if (size_encrypted <= capacity) std::memcpy(output, encrypted.pbData, size_encrypted);
    LocalFree(encrypted.pbData);
    return size_encrypted <= capacity ? static_cast<int>(size_encrypted) : -10;
  }
  return 0;  // Another capture is needed.
}

int CompareFingerprint(Byte* sample, UInt sample_size, Byte* protected_data,
                       UInt protected_size) {
  Library engine(L"dpfj.dll");
  const auto compare = engine.get<Compare>("dpfj_compare");
  if (!compare) return -1;

  DATA_BLOB ciphertext{protected_size, protected_data};
  DATA_BLOB plaintext{};
  if (!CryptUnprotectData(&ciphertext, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &plaintext)) return -10;
  UInt score = 0;
  const int status = compare(kTemplateFormat, sample, sample_size, 0, kTemplateFormat,
                             plaintext.pbData, plaintext.cbData, 0, &score);
  SecureZeroMemory(plaintext.pbData, plaintext.cbData);
  LocalFree(plaintext.pbData);
  if (status != 0 || score > INT_MAX) return -9;
  return static_cast<int>(score);
}
}  // namespace

extern "C" __declspec(dllexport) int shiftline_windows_is_arm64() {
  USHORT process_machine = 0;
  USHORT native_machine = 0;
  return IsWow64Process2(GetCurrentProcess(), &process_machine, &native_machine) &&
         native_machine == IMAGE_FILE_MACHINE_ARM64;
}

extern "C" __declspec(dllexport) int shiftline_capture_fingerprint(
    Byte* output, UInt capacity, UInt timeout) {
  const std::lock_guard<std::mutex> lock(sdk_mutex);
  return CaptureFingerprint(output, capacity, timeout);
}

extern "C" __declspec(dllexport) int shiftline_enroll_fingerprint(
    Byte* samples, UInt length, Byte* output, UInt capacity) {
  const std::lock_guard<std::mutex> lock(sdk_mutex);
  return EnrollFingerprint(samples, length, output, capacity);
}

extern "C" __declspec(dllexport) int shiftline_compare_fingerprint(
    Byte* sample, UInt sample_size, Byte* protected_data, UInt protected_size) {
  const std::lock_guard<std::mutex> lock(sdk_mutex);
  return CompareFingerprint(sample, sample_size, protected_data, protected_size);
}
