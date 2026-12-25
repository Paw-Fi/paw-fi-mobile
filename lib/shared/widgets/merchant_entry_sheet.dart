import 'package:flutter/material.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/ui/notifications/app_toast.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<bool> showAnalyzedMerchantCandidateSheet({
  required BuildContext context,
  required String transactionId,
  required String query,
  required List<Map<String, String>> candidates,
}) async {
  final selected = await showModalBottomSheet<Map<String, String>>(
    context: context,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.sheetBackground,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(sheetContext.l10n.chooseMerchant,
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(sheetContext.l10n.transactionAlreadySaved),
          const SizedBox(height: 12),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: candidates.length,
              itemBuilder: (_, index) {
                final candidate = candidates[index];
                return ListTile(
                  leading: SizedBox.square(
                    dimension: 36,
                    child: MerchantCandidateLogo(
                      domain: candidate['domain'] ?? '',
                      fallback: const Icon(Icons.storefront_outlined),
                    ),
                  ),
                  title: Text(candidate['name'] ?? ''),
                  subtitle: Text(candidate['domain'] ?? ''),
                  onTap: () => Navigator.of(sheetContext).pop(candidate),
                );
              },
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(sheetContext).pop(),
            child: Text(sheetContext.l10n.notNow),
          ),
        ],
      ),
    ),
  );
  if (selected == null || !context.mounted) return false;
  try {
    final response = await Supabase.instance.client.functions.invoke(
      'merchant-user-search',
      body: {
        'action': 'select',
        'query': query,
        'transactionId': transactionId,
        'selectedName': selected['name'],
        'selectedDomain': selected['domain'],
        'selectedSource': 'logo_dev',
      },
    );
    return response.data is Map && (response.data as Map)['success'] == true;
  } on Exception {
    if (context.mounted) {
      AppToast.error(context, context.l10n.anUnexpectedErrorOccurred);
    }
    return false;
  }
}
