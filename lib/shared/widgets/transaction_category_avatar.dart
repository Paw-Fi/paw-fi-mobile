import 'package:flutter/material.dart';
import 'package:moneko/features/home/presentation/constants/category_constants.dart';
import 'package:moneko/shared/widgets/merchant_logo.dart';

/// Shared leading avatar for transaction and recurring transaction rows.
class TransactionCategoryAvatar extends StatelessWidget {
  const TransactionCategoryAvatar({
    super.key,
    required this.category,
    this.categoryIconKey,
    this.merchantId,
    this.merchantDomain,
    this.merchantLogoUrl,
    this.merchantStructuredName,
    this.merchantName,
    this.useCustomCategoryStyleOverrides = false,
    this.size = 36,
    this.imageSize = 20,
  });

  final String category;
  final String? categoryIconKey;
  final String? merchantId;
  final String? merchantDomain;
  final String? merchantLogoUrl;
  final String? merchantStructuredName;
  final String? merchantName;
  final bool useCustomCategoryStyleOverrides;
  final double size;
  final double imageSize;

  @override
  Widget build(BuildContext context) {
    final showSavedIcon =
        getCustomCategoryIconImageAsset(categoryIconKey) != null;
    final hasMerchantLogo = !showSavedIcon &&
        buildMerchantLogoUrl(
              logoUrl: merchantLogoUrl,
              merchantId: merchantId,
              domain: merchantDomain,
              merchantStructuredName: merchantStructuredName,
              merchantName: merchantName,
            ) !=
            null;
    final categoryIcon = buildCategoryIcon(category,
        size: imageSize,
        savedIconKey: categoryIconKey,
        useCustomStyleOverrides: useCustomCategoryStyleOverrides);
    final artwork = showSavedIcon
        ? categoryIcon
        : MerchantLogo(
            merchantId: merchantId,
            domain: merchantDomain,
            logoUrl: merchantLogoUrl,
            merchantStructuredName: merchantStructuredName,
            merchantName: merchantName,
            fallback: categoryIcon,
          );

    if (hasMerchantLogo) {
      return ClipOval(
        child: SizedBox.square(dimension: size, child: artwork),
      );
    }

    final colorScheme = Theme.of(context).colorScheme;
    return ClipOval(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: colorScheme.onSurface.withValues(alpha: 0.04),
          shape: BoxShape.circle,
        ),
        child: artwork,
      ),
    );
  }
}
