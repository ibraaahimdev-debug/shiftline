/// Local backup folder: automatic daily copies and safety copies taken before
/// a restore or reset. Unavailable on the web, where there is no file system.
library;

export 'backup_folder_stub.dart' if (dart.library.io) 'backup_folder_io.dart';
