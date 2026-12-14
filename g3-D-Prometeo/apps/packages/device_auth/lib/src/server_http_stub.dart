/// Stub para plataformas sin `dart:io`; el descubrimiento LAN es nativo.
Object createPrometeoHttpClient() {
  throw UnsupportedError('El descubrimiento LAN solo está disponible en nativo');
}
