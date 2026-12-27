import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Formats a media upload or picker error into a clear, actionable message.
String formatMediaUploadError(
  Object error, {
  required String fallback,
}) {
  if (error is ApiException) {
    final isOffline =
        error.error.code == ApiErrorCodes.networkError || error.statusCode == 0;
    if (isOffline) {
      return 'You are offline. Photo and PDF uploads require an active '
          'network connection.';
    }
    return error.error.message;
  }
  return fallback;
}

/// Live upload progress bar showing a determinate percentage bar when
/// [progress] is in `[0.0, 1.0]`, and an indeterminate bar otherwise.
class MediaUploadProgressBar extends StatelessWidget {
  const MediaUploadProgressBar({
    required this.progress,
    this.label = 'Uploading',
    this.progressBarKey,
    this.statusTextKey,
    super.key,
  });

  /// Normalized fraction (`0.0..1.0`) for determinate progress, or `null` /
  /// negative / `NaN` for indeterminate fallback.
  final double? progress;
  final String label;
  final Key? progressBarKey;
  final Key? statusTextKey;

  double? get _determinateValue {
    final value = progress;
    if (value == null || value.isNaN || value < 0) {
      return null;
    }
    return value.clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final determinate = _determinateValue;
    final statusText = determinate != null
        ? '$label ${(determinate * 100).round()}%'
        : '$label...';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        LinearProgressIndicator(
          key: progressBarKey,
          value: determinate,
        ),
        const SizedBox(height: 6),
        Text(
          statusText,
          key: statusTextKey,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Consistent error banner with an optional glove-friendly Retry action for
/// media uploads.
class MediaUploadErrorBanner extends StatelessWidget {
  const MediaUploadErrorBanner({
    required this.message,
    this.onRetry,
    this.bannerKey,
    this.retryButtonKey,
    super.key,
  });

  final String message;
  final VoidCallback? onRetry;
  final Key? bannerKey;
  final Key? retryButtonKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: bannerKey,
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(width: 12),
            OutlinedButton.icon(
              key: retryButtonKey,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(88, 56),
                foregroundColor: theme.colorScheme.onErrorContainer,
                side: BorderSide(color: theme.colorScheme.onErrorContainer),
              ),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ],
      ),
    );
  }
}
