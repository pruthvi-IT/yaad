import 'dart:math' as math;

/// Computes the dot product of two equal-length vectors.
///
/// Throws [ArgumentError] if the vectors have different dimensions, catching
/// accidental comparisons between incompatible embedding models.
double dot(List<double> a, List<double> b) {
  if (a.length != b.length) {
    throw ArgumentError(
      'Vectors from different models: ${a.length} and ${b.length}',
    );
  }
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += a[i] * b[i];
  }
  return sum;
}

/// Scales [v] to unit length (L2 norm = 1) so cosine similarity is just [dot].
List<double> normalize(List<double> v) {
  final length = math.sqrt(dot(v, v));
  if (length == 0.0) return List<double>.from(v);
  return List<double>.generate(v.length, (i) => v[i] / length);
}

/// Computes cosine similarity between two vectors in [-1, 1].
double cosine(List<double> a, List<double> b) => dot(normalize(a), normalize(b));
