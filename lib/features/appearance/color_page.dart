import 'package:material_ui/material_ui.dart';

import '../../data/appearance_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'appearance_controller.dart';

/// Cores prontas: tons suaves, todos no mesmo tema escuro. `null` é o azul
/// padrão.
const colorPresets = <(String, AppTint?)>[
  ('Azul', null),
  ('Índigo', AppTint(hue: 238)),
  ('Roxo', AppTint(hue: 268)),
  ('Rosa', AppTint(hue: 330, intensity: 0.85)),
  ('Terracota', AppTint(hue: 14, intensity: 0.85)),
  ('Âmbar', AppTint(hue: 38, intensity: 0.8)),
  ('Oliva', AppTint(hue: 75, intensity: 0.7)),
  ('Verde', AppTint(hue: 145, intensity: 0.8)),
  ('Petróleo', AppTint(hue: 185, intensity: 0.85)),
  ('Grafite', AppTint(hue: 214, intensity: 0.15)),
];

/// Ajustes > Cor do app: escolhe a cor base da interface. Tudo muda na hora;
/// o fundo continua escuro e o texto continua suave em qualquer cor.
class ColorPage extends StatelessWidget {
  const ColorPage({super.key, required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cor do app')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _Body(controller: controller),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tint = controller.tint;
    final hue = tint?.hue ?? AppPalette.standardHue;
    final intensity = tint?.intensity ?? 1.0;

    return ListView(
      padding: withSystemBottom(
        context,
        const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.xs,
            vertical: Space.sm,
          ),
          child: Text(
            'Escolha a cor base. O fundo continua escuro e o texto continua '
            'suave, só o tom muda. Fica salvo neste aparelho.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SectionLabel('Cores prontas'),
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            for (final (name, preset) in colorPresets)
              _Swatch(
                name: name,
                palette: preset == null
                    ? AppPalette.standard
                    : AppPalette.tinted(
                        hue: preset.hue,
                        intensity: preset.intensity,
                      ),
                selected: preset == tint,
                onTap: () => controller.choose(preset),
              ),
          ],
        ),
        const SectionLabel('Personalizar'),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.lg,
              Space.md,
              Space.lg,
              Space.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Tom', style: theme.textTheme.titleSmall),
                const SizedBox(height: Space.sm),
                _HueStrip(intensity: intensity),
                Slider(
                  key: const Key('cor-tom'),
                  value: hue,
                  max: 359,
                  label: 'Tom',
                  onChanged: (v) =>
                      controller.preview(AppTint(hue: v, intensity: intensity)),
                  onChangeEnd: (v) =>
                      controller.choose(AppTint(hue: v, intensity: intensity)),
                ),
                Text('Intensidade', style: theme.textTheme.titleSmall),
                Slider(
                  key: const Key('cor-intensidade'),
                  value: intensity.clamp(
                    AppPalette.minIntensity,
                    AppPalette.maxIntensity,
                  ),
                  max: AppPalette.maxIntensity,
                  onChanged: (v) =>
                      controller.preview(AppTint(hue: hue, intensity: v)),
                  onChangeEnd: (v) =>
                      controller.choose(AppTint(hue: hue, intensity: v)),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final t in ['Cinza', 'Mais cor'])
                      Text(
                        t,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (tint != null) ...[
          const SizedBox(height: Space.md),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.restart_alt),
              label: const Text('Voltar ao azul padrão'),
              onPressed: () => controller.choose(null),
            ),
          ),
        ],
      ],
    );
  }
}

/// Amostra de uma cor pronta: o fundo, um cartão e a cor de destaque.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.name,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.card,
        child: Container(
          width: 96,
          padding: const EdgeInsets.all(Space.sm),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: Radii.card,
            border: Border.all(
              color: selected ? scheme.primary : palette.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 36,
                padding: const EdgeInsets.all(Space.sm),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Row(
                  children: [
                    CircleAvatar(radius: 8, backgroundColor: palette.primary),
                    const SizedBox(width: Space.xs + 2),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: palette.textMuted,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (selected)
                    Icon(Icons.check, size: 16, color: palette.primary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Faixa com todos os tons, para guiar o controle "Tom".
class _HueStrip extends StatelessWidget {
  const _HueStrip({required this.intensity});

  final double intensity;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Alinha com a trilha do Slider logo abaixo.
      padding: const EdgeInsets.symmetric(horizontal: Space.xl),
      child: Container(
        height: 12,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          gradient: LinearGradient(
            colors: [
              for (var h = 0; h <= 360; h += 30)
                AppPalette.tinted(
                  hue: h.toDouble(),
                  intensity: intensity,
                ).primary,
            ],
          ),
        ),
      ),
    );
  }
}
