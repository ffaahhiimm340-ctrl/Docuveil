// docuveil_trace.exe: records which programs use files in the owner's
// watched folders, for Docuveil's "Folder activity" screen.
//
// It reads Windows' own file activity log (ETW, Microsoft-Windows-Kernel-File)
// in real time, which needs administrator rights, so Docuveil starts it once
// through a scheduled task with "highest privileges".
//
// Usage: docuveil_trace.exe "<folder>"
//   <folder>\trace-config.txt   line 1: Docuveil's process id; other lines:
//                               folders to watch.
//   <folder>\trace-stop         if present, stop (Folder activity switched off).
//
// It keeps recording while Docuveil is closed (and starts at sign-in, from the
// scheduled task); Docuveil reads what was saved the next time it opens.
//   <folder>\events\*.jsonl     what we write: one JSON object per line.
//   <folder>\open-now.json      files open right now.
//
// Nothing leaves the computer. Only files under the watched folders are kept.

#define WIN32_LEAN_AND_MEAN
#define INITGUID
#include <windows.h>
#include <evntrace.h>
#include <evntcons.h>
#include <tdh.h>

#include <atomic>
#include <cstdio>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

#pragma comment(lib, "tdh.lib")
#pragma comment(lib, "advapi32.lib")

// Microsoft-Windows-Kernel-File
static const GUID kKernelFile = {0xEDD08927, 0x9CC4, 0x4E65, {0xB9, 0x70, 0xC2, 0x56, 0x0F, 0xB5, 0xC2, 0x89}};
static const wchar_t* kSession = L"DocuveilFileActivity";

// Kernel-File keywords: FILEIO 0x20, CREATE 0x80, WRITE 0x200,
// DELETE_PATH 0x400, RENAME_SETLINK_PATH 0x800, CREATE_NEW_FILE 0x1000.
static const ULONGLONG kKeywords = 0x20 | 0x80 | 0x200 | 0x400 | 0x800 | 0x1000;

enum : USHORT { kCreate = 12, kClose = 14, kWrite = 16, kDeletePath = 26, kRenamePath = 27, kCreateNewFile = 30 };

struct Root {
  std::wstring device;  // \device\harddiskvolume3\users\me\downloads (lower case)
  std::wstring dos;     // C:\Users\me\Downloads
  bool file = false;    // one guarded file (and its -journal, -wal ...)
};

struct OpenEntry {
  DWORD pid;
  std::wstring path;  // drive-letter form
  ULONGLONG opened;   // unix ms
  ULONGLONG written = 0;
};

static std::mutex g_lock;
static std::vector<Root> g_roots;
static std::unordered_map<ULONGLONG, OpenEntry> g_open;  // by FileObject
static std::vector<std::string> g_lines;                 // waiting to be written
static std::unordered_map<DWORD, std::wstring> g_names;  // pid -> program path
static std::atomic<bool> g_stop{false};
static std::wstring g_dir;

static std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), nullptr, 0, nullptr, nullptr);
  std::string s(n, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), (int)w.size(), s.data(), n, nullptr, nullptr);
  return s;
}

static std::string Json(const std::wstring& w) {
  std::string s = Utf8(w), o = "\"";
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += (char)c; }
    else if (c < 0x20) { char b[8]; sprintf_s(b, "\\u%04x", c); o += b; }
    else o += (char)c;
  }
  return o + "\"";
}

static std::wstring Lower(std::wstring s) {
  CharLowerBuffW(s.data(), (DWORD)s.size());
  return s;
}

static ULONGLONG UnixMs(LONGLONG fileTime) {
  return (ULONGLONG)((fileTime - 116444736000000000LL) / 10000);
}

static ULONGLONG NowMs() {
  FILETIME ft;
  GetSystemTimeAsFileTime(&ft);
  return UnixMs(((LONGLONG)ft.dwHighDateTime << 32) | ft.dwLowDateTime);
}

static std::wstring ProgramOf(DWORD pid) {
  auto it = g_names.find(pid);
  if (it != g_names.end()) return it->second;
  std::wstring name = L"pid " + std::to_wstring(pid);
  if (pid == 4) name = L"System";
  HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (h) {
    wchar_t buf[MAX_PATH * 2];
    DWORD len = MAX_PATH * 2;
    if (QueryFullProcessImageNameW(h, 0, buf, &len)) name.assign(buf, len);
    CloseHandle(h);
  }
  g_names[pid] = name;
  return name;
}

// \Device\HarddiskVolume3\Users\... -> C:\Users\... when under a watched root.
// Docuveil's own process (line 1 of the config).
static DWORD g_parent = 0;

static bool UnderRoot(const std::wstring& devicePath, std::wstring* dosPath, DWORD pid) {
  std::wstring low = Lower(devicePath);
  for (const auto& r : g_roots) {
    if (low.size() >= r.device.size() && low.compare(0, r.device.size(), r.device) == 0 &&
        (r.file ? (low.size() == r.device.size() || low[r.device.size()] == L'-')
                : (low.size() > r.device.size() && low[r.device.size()] == L'\\'))) {
      // Docuveil using its own vault is not news; anyone else is.
      if (r.file && pid == g_parent) return false;
      *dosPath = r.dos + devicePath.substr(r.device.size());
      return true;
    }
  }
  return false;
}

static bool Prop(PEVENT_RECORD ev, const wchar_t* name, std::vector<BYTE>* out) {
  PROPERTY_DATA_DESCRIPTOR d{};
  d.PropertyName = (ULONGLONG)name;
  d.ArrayIndex = ULONG_MAX;
  ULONG size = 0;
  if (TdhGetPropertySize(ev, 0, nullptr, 1, &d, &size) != ERROR_SUCCESS || size == 0) return false;
  out->resize(size);
  return TdhGetProperty(ev, 0, nullptr, 1, &d, size, out->data()) == ERROR_SUCCESS;
}

static bool PropString(PEVENT_RECORD ev, const wchar_t* name, std::wstring* s) {
  std::vector<BYTE> b;
  if (!Prop(ev, name, &b) || b.size() < 2) return false;
  s->assign((const wchar_t*)b.data(), b.size() / 2);
  while (!s->empty() && s->back() == L'\0') s->pop_back();
  return true;
}

static bool PropNumber(PEVENT_RECORD ev, const wchar_t* name, ULONGLONG* v) {
  std::vector<BYTE> b;
  if (!Prop(ev, name, &b)) return false;
  *v = 0;
  memcpy(v, b.data(), b.size() < 8 ? b.size() : 8);
  return true;
}

static void Emit(ULONGLONG t, DWORD pid, const char* op, const std::wstring& path, LONGLONG heldMs = -1,
                 ULONGLONG written = 0) {
  std::ostringstream o;
  o << "{\"t\":" << t << ",\"pid\":" << pid << ",\"app\":" << Json(ProgramOf(pid)) << ",\"op\":\"" << op
    << "\",\"path\":" << Json(path);
  if (heldMs >= 0) o << ",\"held_ms\":" << heldMs;
  if (written) o << ",\"written\":" << written;
  o << "}";
  g_lines.push_back(o.str());
}

static void WINAPI OnEvent(PEVENT_RECORD ev) {
  if (!IsEqualGUID(ev->EventHeader.ProviderId, kKernelFile)) return;
  const USHORT id = ev->EventHeader.EventDescriptor.Id;
  if (id != kCreate && id != kClose && id != kWrite && id != kDeletePath && id != kRenamePath &&
      id != kCreateNewFile)
    return;
  const DWORD pid = ev->EventHeader.ProcessId;
  if (pid == GetCurrentProcessId()) return;  // our own output files
  const ULONGLONG t = UnixMs(ev->EventHeader.TimeStamp.QuadPart);
  std::lock_guard<std::mutex> lock(g_lock);

  if (id == kCreate || id == kCreateNewFile) {
    std::wstring name, dos;
    if (!PropString(ev, L"FileName", &name) || !UnderRoot(name, &dos, pid)) return;
    ULONGLONG options = 0;
    PropNumber(ev, L"CreateOptions", &options);
    if (options & 0x1) return;  // FILE_DIRECTORY_FILE: a folder listing, not a file
    ProgramOf(pid);  // name it now, while it runs (it may have ended by the close)
    if (id == kCreateNewFile) {
      Emit(t, pid, "created", dos);
      return;
    }
    ULONGLONG fo = 0;
    if (!PropNumber(ev, L"FileObject", &fo)) return;
    g_open[fo] = OpenEntry{pid, dos, t};  // reported when closed, with how long it was open
  } else if (id == kWrite) {
    ULONGLONG fo = 0, size = 0;
    if (g_open.empty() || !PropNumber(ev, L"FileObject", &fo)) return;
    auto it = g_open.find(fo);
    if (it == g_open.end()) return;
    PropNumber(ev, L"IOSize", &size);
    it->second.written += size;
  } else if (id == kClose) {
    ULONGLONG fo = 0;
    if (g_open.empty() || !PropNumber(ev, L"FileObject", &fo)) return;
    auto it = g_open.find(fo);
    if (it == g_open.end()) return;
    const OpenEntry& f = it->second;
    Emit(f.opened, f.pid, f.written ? "wrote" : "used", f.path, (LONGLONG)(t - f.opened), f.written);
    g_open.erase(it);
  } else {
    std::wstring name, dos;
    if (!PropString(ev, L"FilePath", &name) || !UnderRoot(name, &dos, pid)) return;
    Emit(t, pid, id == kDeletePath ? "deleted" : "renamed", dos);
  }
}

static std::vector<std::wstring> ReadLines(const std::wstring& file) {
  std::vector<std::wstring> out;
  HANDLE h = CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                         nullptr, OPEN_EXISTING, 0, nullptr);
  if (h == INVALID_HANDLE_VALUE) return out;
  std::string data;
  char buf[4096];
  DWORD got = 0;
  while (ReadFile(h, buf, sizeof buf, &got, nullptr) && got) data.append(buf, got);
  CloseHandle(h);
  int n = MultiByteToWideChar(CP_UTF8, 0, data.data(), (int)data.size(), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, data.data(), (int)data.size(), w.data(), n);
  std::wstringstream ss(w);
  std::wstring line;
  while (std::getline(ss, line)) {
    while (!line.empty() && (line.back() == L'\r' || line.back() == L' ')) line.pop_back();
    if (!line.empty()) out.push_back(line);
  }
  return out;
}

// Reads trace-config.txt: returns Docuveil's pid (0 if missing) and sets roots.
static DWORD LoadConfig() {
  auto lines = ReadLines(g_dir + L"\\trace-config.txt");
  if (lines.empty()) return 0;
  DWORD pid = (DWORD)_wtoi(lines[0].c_str());
  std::vector<Root> roots;
  for (size_t i = 1; i < lines.size(); i++) {
    std::wstring dos = lines[i];
    // "=C:\...\vault.db": one file Docuveil guards (its failsafe).
    bool file = !dos.empty() && dos[0] == L'=';
    if (file) dos = dos.substr(1);
    while (!dos.empty() && dos.back() == L'\\') dos.pop_back();
    if (dos.size() < 3 || dos[1] != L':') continue;
    wchar_t target[MAX_PATH];
    std::wstring drive = dos.substr(0, 2);
    if (!QueryDosDeviceW(drive.c_str(), target, MAX_PATH)) continue;
    roots.push_back(Root{Lower(std::wstring(target) + dos.substr(2)), dos, file});
  }
  std::lock_guard<std::mutex> lock(g_lock);
  g_roots = roots;
  g_parent = pid;
  return pid;
}

static void WriteFileAtomic(const std::wstring& path, const std::string& text) {
  std::wstring tmp = path + L".tmp";
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    f << text;
  }
  MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING);
}

// Event files waiting for Docuveil; past this many, new activity is dropped
// rather than filling the disk while Docuveil stays closed.
static const int kMaxWaitingFiles = 5000;

static int WaitingFiles() {
  int n = 0;
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW((g_dir + L"\\events\\*.jsonl").c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) return 0;
  do n++; while (FindNextFileW(h, &fd));
  FindClose(h);
  return n;
}

// [events]: also write the waiting activity to an events file (every 2 s
// while Docuveil runs, every minute while it is closed).
static void Flush(bool events = true) {
  std::vector<std::string> lines;
  std::string openNow = "[";
  {
    std::lock_guard<std::mutex> lock(g_lock);
    if (events) lines.swap(g_lines);
    bool first = true;
    for (const auto& [fo, f] : g_open) {
      if (!first) openNow += ",";
      first = false;
      openNow += "{\"pid\":" + std::to_string(f.pid) + ",\"app\":" + Json(ProgramOf(f.pid)) +
                 ",\"path\":" + Json(f.path) + ",\"since\":" + std::to_string(f.opened) + "}";
    }
  }
  openNow += "]";
  WriteFileAtomic(g_dir + L"\\open-now.json", openNow);
  if (lines.empty() || WaitingFiles() >= kMaxWaitingFiles) return;
  std::string text;
  for (const auto& l : lines) text += l + "\n";
  CreateDirectoryW((g_dir + L"\\events").c_str(), nullptr);
  WriteFileAtomic(g_dir + L"\\events\\" + std::to_wstring(NowMs()) + L".jsonl", text);
}

static void StopSession() {
  std::vector<BYTE> buf(sizeof(EVENT_TRACE_PROPERTIES) + 1024, 0);
  auto* p = (EVENT_TRACE_PROPERTIES*)buf.data();
  p->Wnode.BufferSize = (ULONG)buf.size();
  p->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  ControlTraceW(0, kSession, p, EVENT_TRACE_CONTROL_STOP);
}

int wmain(int argc, wchar_t** argv) {
  if (argc < 2) {
    fwprintf(stderr, L"usage: docuveil_trace.exe <folder>\n");
    return 2;
  }
  g_dir = argv[1];
  while (!g_dir.empty() && (g_dir.back() == L'\\' || g_dir.back() == L'"')) g_dir.pop_back();
  HANDLE single = CreateMutexW(nullptr, TRUE, L"Global\\DocuveilFileActivity");
  if (single && GetLastError() == ERROR_ALREADY_EXISTS) return 0;  // already running
  // Switched off: stay off, also when started at sign-in. Docuveil removes
  // this file when Folder activity is switched on again.
  if (GetFileAttributesW((g_dir + L"\\trace-stop").c_str()) != INVALID_FILE_ATTRIBUTES) return 0;

  DWORD parent = LoadConfig();
  if (!parent) {
    std::wstring why = L"No settings in " + g_dir + L"\\trace-config.txt (error " +
                       std::to_wstring(GetLastError()) + L")";
    WriteFileAtomic(g_dir + L"\\trace-error.txt", Utf8(why));
    return 3;
  }

  StopSession();  // left over from a crash
  std::vector<BYTE> buf(sizeof(EVENT_TRACE_PROPERTIES) + 1024, 0);
  auto* props = (EVENT_TRACE_PROPERTIES*)buf.data();
  props->Wnode.BufferSize = (ULONG)buf.size();
  props->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
  props->Wnode.ClientContext = 2;  // system time stamps
  props->LogFileMode = EVENT_TRACE_REAL_TIME_MODE;
  props->BufferSize = 64;
  props->MinimumBuffers = 8;
  props->MaximumBuffers = 64;
  props->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  TRACEHANDLE session = 0;
  ULONG rc = StartTraceW(&session, kSession, props);
  if (rc != ERROR_SUCCESS) {
    WriteFileAtomic(g_dir + L"\\trace-error.txt", "StartTrace failed: " + std::to_string(rc));
    return 4;
  }
  rc = EnableTraceEx2(session, &kKernelFile, EVENT_CONTROL_CODE_ENABLE_PROVIDER, TRACE_LEVEL_VERBOSE,
                      kKeywords, 0, 0, nullptr);
  if (rc != ERROR_SUCCESS) {
    WriteFileAtomic(g_dir + L"\\trace-error.txt", "EnableTrace failed: " + std::to_string(rc));
    StopSession();
    return 5;
  }

  EVENT_TRACE_LOGFILEW log{};
  log.LoggerName = (LPWSTR)kSession;
  log.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
  log.EventRecordCallback = OnEvent;
  TRACEHANDLE consumer = OpenTraceW(&log);
  if (consumer == INVALID_PROCESSTRACE_HANDLE) {
    WriteFileAtomic(g_dir + L"\\trace-error.txt", "OpenTrace failed: " + std::to_string(GetLastError()));
    StopSession();
    return 6;
  }
  DeleteFileW((g_dir + L"\\trace-error.txt").c_str());
  std::thread reader([&] { ProcessTrace(&consumer, 1, nullptr, nullptr); });

  // Every 2 s: write what we saw (every minute while Docuveil is closed).
  // Stop only when Folder activity is switched off.
  ULONGLONG lastEvents = 0;
  while (!g_stop) {
    Sleep(2000);
    DWORD pid = LoadConfig();
    if (pid) parent = pid;
    HANDLE p = OpenProcess(SYNCHRONIZE, FALSE, parent);
    bool alive = p && WaitForSingleObject(p, 0) == WAIT_TIMEOUT;
    if (p) CloseHandle(p);
    ULONGLONG now = GetTickCount64();
    bool events = alive || now - lastEvents >= 60000;
    if (events) lastEvents = now;
    Flush(events);
    if (GetFileAttributesW((g_dir + L"\\trace-stop").c_str()) != INVALID_FILE_ATTRIBUTES) g_stop = true;
  }
  StopSession();
  CloseTrace(consumer);
  reader.join();
  Flush();
  DeleteFileW((g_dir + L"\\open-now.json").c_str());
  return 0;
}
