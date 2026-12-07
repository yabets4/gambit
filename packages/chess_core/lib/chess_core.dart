/// Platform-free core of the chess trainer.
///
/// No Flutter imports here: the desktop app and the future phone app both use it.
library;

export 'src/analysis.dart';
export 'src/describe.dart';
export 'src/explorer_service.dart';
export 'src/gambit.dart';
export 'src/importers.dart';
export 'src/metrics.dart';
export 'src/metrics_service.dart';
export 'src/models.dart';
export 'src/hub_client.dart';
export 'src/journal.dart';
export 'src/journal_service.dart';
export 'src/move_class.dart';
export 'src/offline.dart';
export 'src/openings.dart';
export 'src/openings_service.dart';
export 'src/puzzle_service.dart';
export 'src/replay.dart';
export 'src/review.dart';
export 'src/store.dart';
export 'src/engine/cloud_eval.dart';
export 'src/engine/engine_service.dart';
export 'src/engine/uci.dart';
export 'src/engine/uci_process.dart';
export 'src/jobs.dart';
export 'src/engine/download.dart';
export 'src/coach/acp.dart';
export 'src/coach/coach.dart';
export 'src/coach/explain.dart';
export 'src/coach/llm.dart';
export 'src/coach/tools.dart';
export 'src/server/api.dart';
export 'src/server/api_error.dart';
export 'src/server/in_process_client.dart';
export 'src/server/pairing.dart';
export 'src/server/hub_server.dart';
export 'src/server/merge.dart';
