import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../services/supabase/supabase_service.dart';
import '../../data/transfer_api.dart';

final transferApiProvider = Provider<TransferApi>((ref) => SupabaseTransferApi(SupabaseService.client));

/// The Home "Transfer requests" card's data. Reloaded by `refreshHomeData`, pull-to-refresh and after
/// every button on the card.
final transferHomeProvider = FutureProvider.autoDispose<TransferHome>((ref) => ref.watch(transferApiProvider).home());
