// Implementierung der C-Schnittstelle aus CAtracDEnc.h über TAtrac3Encoder aus atracdenc.
//
// Wie das Kommandozeilenprogramm von atracdenc (main.cpp, PrepareAtrac3Encoder), nur ohne
// Dateien: Die Frames landen statt in einer OMA-Datei direkt beim Aufrufer. Web MiniDisc Pro
// ruft `atracdenc -e atrac3 --bitrate 128` bzw. `--bitrate 64` auf und schneidet vom Ergebnis
// den 96 Byte langen OMA-Kopf ab; übrig bleiben genau diese Frames.

#include "CAtracDEnc.h"

#include "atrac3denc.h"

#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <vector>

using namespace NAtracDEnc;

namespace {

// Bitraten, die `TAtrac3Data::GetContainerParamsForBitrate` auf LP2 (384 Byte, ohne Joint
// Stereo) und LP4 (192 Byte, Joint Stereo) abbildet.
constexpr uint32_t kBitrateLP2 = 132300;
constexpr uint32_t kBitrateLP4 = 66150;

// atracdenc füllt beim ersten Encoder gemeinsame Tabellen ohne Sperre (ATH in
// atrac3_bitstream.cpp, QmfWindow in qmf.cpp); danach werden sie nur noch gelesen. Das
// Kommandozeilenprogramm hat nur einen Encoder, hier können mehrere gleichzeitig entstehen.
// Deshalb entstehen sie nacheinander; kodieren dürfen sie dann parallel.
std::mutex CreateMutex;

bool BitrateForMode(catracdenc_mode mode, uint32_t *bitrate) {
    switch (mode) {
    case CATRACDENC_LP2: *bitrate = kBitrateLP2; return true;
    case CATRACDENC_LP4: *bitrate = kBitrateLP4; return true;
    }
    return false;
}

// Nimmt die Frames des Encoders entgegen und kopiert sie in den Puffer des Aufrufers.
class TFrameSink : public ICompressedOutput {
public:
    explicit TFrameSink(size_t frameSize) : FrameSize(frameSize) {}

    void WriteFrame(std::vector<char> data) override {
        if (Target == nullptr || Written || data.size() != FrameSize) {
            Failed = true;
            return;
        }
        std::memcpy(Target, data.data(), FrameSize);
        Written = true;
    }

    std::string GetName() const override { return "MacMiniDisc"; }
    size_t GetChannelNum() const override { return CATRACDENC_CHANNELS; }

    const size_t FrameSize;
    uint8_t *Target = nullptr;
    bool Written = false;
    bool Failed = false;
};

} // namespace

struct catracdenc_encoder {
    TFrameSink *Sink = nullptr; // gehört dem Encoder
    std::unique_ptr<TAtrac3Encoder> Encoder;
    TPCMEngine::TProcessLambda Process;
    std::vector<float> Block = std::vector<float>(CATRACDENC_SAMPLES_PER_BLOCK * CATRACDENC_CHANNELS);
    bool Broken = false;
};

extern "C" {

size_t catracdenc_frame_size(catracdenc_mode mode) {
    uint32_t bitrate = 0;
    if (!BitrateForMode(mode, &bitrate)) {
        return 0;
    }
    return NAtrac3::TAtrac3Data::GetContainerParamsForBitrate(bitrate)->FrameSz;
}

uint32_t catracdenc_bitrate(catracdenc_mode mode) {
    uint32_t bitrate = 0;
    if (!BitrateForMode(mode, &bitrate)) {
        return 0;
    }
    return NAtrac3::TAtrac3Data::GetContainerParamsForBitrate(bitrate)->Bitrate;
}

catracdenc_encoder *catracdenc_create(catracdenc_mode mode) {
    uint32_t bitrate = 0;
    if (!BitrateForMode(mode, &bitrate)) {
        return nullptr;
    }
    try {
        std::unique_ptr<catracdenc_encoder> result(new catracdenc_encoder);
        auto sink = std::make_unique<TFrameSink>(catracdenc_frame_size(mode));
        result->Sink = sink.get();
        // Wie atracdenc ohne Zusatzoptionen: Gain Control und tonale Komponenten an,
        // keine feste Bandzahl, kein Protokoll.
        NAtrac3::TAtrac3EncoderSettings settings(bitrate, false, false, CATRACDENC_CHANNELS, 0);
        std::lock_guard<std::mutex> lock(CreateMutex);
        result->Encoder.reset(new TAtrac3Encoder(std::move(sink), std::move(settings)));
        result->Process = result->Encoder->GetLambda();
        return result.release();
    } catch (...) {
        return nullptr;
    }
}

void catracdenc_destroy(catracdenc_encoder *encoder) {
    delete encoder;
}

catracdenc_result catracdenc_encode(catracdenc_encoder *encoder, const float *block, uint8_t *frame) {
    if (encoder == nullptr || block == nullptr || frame == nullptr || encoder->Broken) {
        return CATRACDENC_ERROR;
    }
    TFrameSink &sink = *encoder->Sink;
    sink.Target = frame;
    sink.Written = false;
    try {
        // Der Encoder darf den Block verändern, deshalb eine Kopie.
        std::memcpy(encoder->Block.data(), block, encoder->Block.size() * sizeof(float));
        const TPCMEngine::ProcessMeta meta = {CATRACDENC_CHANNELS};
        const auto result = encoder->Process(encoder->Block.data(), meta);
        sink.Target = nullptr;
        if (sink.Failed) {
            encoder->Broken = true;
            return CATRACDENC_ERROR;
        }
        if (result == TPCMEngine::EProcessResult::LOOK_AHEAD) {
            return sink.Written ? (encoder->Broken = true, CATRACDENC_ERROR) : CATRACDENC_NO_FRAME;
        }
        if (!sink.Written) {
            encoder->Broken = true;
            return CATRACDENC_ERROR;
        }
        return CATRACDENC_FRAME;
    } catch (...) {
        sink.Target = nullptr;
        encoder->Broken = true;
        return CATRACDENC_ERROR;
    }
}

catracdenc_result catracdenc_finish(catracdenc_encoder *encoder, uint8_t *frame) {
    if (encoder == nullptr) {
        return CATRACDENC_ERROR;
    }
    static const std::vector<float> silence(CATRACDENC_SAMPLES_PER_BLOCK * CATRACDENC_CHANNELS, 0.0f);
    return catracdenc_encode(encoder, silence.data(), frame);
}

} // extern "C"
