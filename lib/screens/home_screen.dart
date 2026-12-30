import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class HomeDestination {
  const HomeDestination({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.badge,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final String? badge;
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.coreFeatures,
    required this.agentFeatures,
    required this.debugFeatures,
  });

  final List<HomeDestination> coreFeatures;
  final List<HomeDestination> agentFeatures;
  final List<HomeDestination> debugFeatures;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Yaad'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: theme.colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Your AI Notes Assistant',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Snap bills & notes, search offline by meaning, ask with verified citations, act safely with Allow gates, and view AI-designed weekly plans.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Notes & Search', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final item in coreFeatures) _FeatureCard(item: item),
          const SizedBox(height: 14),
          Text('Assistant, Agent & Voice', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final item in agentFeatures) _FeatureCard(item: item),
          if (kDebugMode && debugFeatures.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Production Lab (Debug Only)',
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in debugFeatures) _FeatureCard(item: item),
          ],
        ],
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({required this.item});
  final HomeDestination item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.secondaryContainer,
          child: Icon(item.icon, color: theme.colorScheme.onSecondaryContainer),
        ),
        title: Text(item.title),
        subtitle: Text(item.subtitle),
        trailing: item.badge != null
            ? Chip(
                label: Text(item.badge!, style: theme.textTheme.labelSmall),
                visualDensity: VisualDensity.compact,
              )
            : const Icon(Icons.chevron_right),
        onTap: item.onTap,
      ),
    );
  }
}
