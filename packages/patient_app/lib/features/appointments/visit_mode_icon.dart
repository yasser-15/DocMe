import 'package:docme_core/docme_core.dart';
import 'package:flutter/cupertino.dart';

extension VisitModeIcon on VisitMode {
  IconData get icon => switch (this) {
    VisitMode.inPerson => CupertinoIcons.building_2_fill,
    VisitMode.video => CupertinoIcons.videocam_fill,
    VisitMode.homeVisit => CupertinoIcons.house_fill,
  };
}
