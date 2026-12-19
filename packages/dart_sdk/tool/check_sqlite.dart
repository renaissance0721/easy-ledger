import 'package:sqlite3/sqlite3.dart';

void main() {
  final db = sqlite3.openInMemory();
  print(db.select('SELECT sqlite_version() AS version').single['version']);
  db.close();
}
