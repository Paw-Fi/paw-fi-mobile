import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/shared/widgets/moneko_text_form_field.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/features/households/presentation/widgets/household_image_picker.dart';
import '../../core/household_constants.dart';
import 'package:moneko/core/theme/app_theme.dart';

class CreateHouseholdFormContent extends ConsumerWidget {
  const CreateHouseholdFormContent({
    super.key,
    required this.nameController,
    required this.selectedImageUrl,
    required this.selectedImageFile,
    required this.onImageSelected,
    required this.isLoading,
  });

  final TextEditingController nameController;
  final String? selectedImageUrl;
  final File? selectedImageFile;
  final Function(String?, File?) onImageSelected;
  final bool isLoading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Centered Image Picker with softer aesthetic
        Center(
          child: _buildCoverImageSection(context, ref, colorScheme),
        ),
        const SizedBox(height: 48),

        // Minimalist Floating Input
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10.0),
          child: _buildNameInput(context, colorScheme),
        ),
      ],
    );
  }

  Widget _buildCoverImageSection(
      BuildContext context, WidgetRef ref, ColorScheme colorScheme) {
    return Semantics(
      label: HouseholdConstants.coverImageSemanticLabel,
      child: GestureDetector(
        onTap: isLoading
            ? null
            : () => HouseholdImagePicker.showImageSourceModal(
                  context: context,
                  ref: ref,
                  currentImageUrl: selectedImageUrl,
                  onImageSelected: onImageSelected,
                ),
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                color: colorScheme.cardSurface,
                borderRadius:
                    BorderRadius.circular(40), // Softer, more organic radius
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.shadow.withValues(alpha: 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(40),
                child: selectedImageFile != null
                    ? Image.file(
                        selectedImageFile!,
                        fit: BoxFit.cover,
                      )
                    : selectedImageUrl != null
                        ? CachedNetworkImage(
                            imageUrl: selectedImageUrl!,
                            fit: BoxFit.cover,
                            errorWidget: (_, __, ___) =>
                                _buildPlaceholder(colorScheme),
                          )
                        : _buildPlaceholder(colorScheme),
              ),
            ),
            Transform.translate(
              offset: const Offset(4, 4),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colorScheme.cardSurface,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: colorScheme.shadow.withValues(alpha: 0.1),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.edit_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholder(ColorScheme colorScheme) {
    return Center(
      child: Icon(
        Icons.credit_card_rounded,
        size: 40,
        color: colorScheme.mutedForeground.withValues(alpha: 0.3),
      ),
    );
  }

  Widget _buildNameInput(BuildContext context, ColorScheme colorScheme) {
    return Semantics(
      label: context.l10n.householdNameInput,
      textField: true,
      child: MonekoTextFormField(
        controller: nameController,
        enabled: !isLoading,
        placeholder: context.l10n.nameThisSpace,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        maxLines: 1,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 20,
          color: colorScheme.foreground,
          letterSpacing: -0.5,
        ),
        validator: (value) {
          final text = (value ?? nameController.text).trim();
          if (text.isEmpty) {
            return context.l10n.pleaseEnterHouseholdName;
          }
          if (text.length < HouseholdConstants.minNameLength) {
            return context.l10n.nameMinLength(HouseholdConstants.minNameLength);
          }
          if (text.length > HouseholdConstants.maxNameLength) {
            return context.l10n.nameMaxLength(HouseholdConstants.maxNameLength);
          }
          return null;
        },
      ),
    );
  }
}
