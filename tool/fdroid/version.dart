import "dart:io";

/// Android's first-parent build number never resets. Only the public patch
/// number starts over at each release series boundary.
String releaseName(int build) =>
    build < 1001 ? "0.1.$build" : "0.2.${build - 1001}";

void main(List<String> args) {
  stdout.writeln(releaseName(int.parse(args.single)));
}
