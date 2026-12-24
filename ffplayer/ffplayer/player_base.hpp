#ifndef player_base_hpp
#define player_base_hpp

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libswscale/swscale.h>
#include <libavutil/avutil.h>
#include <libavutil/time.h>
#include <libavutil/avstring.h>
#include <libavutil/opt.h>
#include <libavutil/bprint.h>
#include <libavutil/display.h>
#include <libavutil/avutil.h>
#include <libswresample/swresample.h>
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>

#include "ebur128.h"
}

#include <string>
#include <thread>
#include <memory>
#include <deque>
#include <queue>
#include <utility>
#include <chrono>
#include <atomic>
#include <list>
#include <sstream>
#include <cmath>

#include "packetQueue.hpp"
#include "player_param.hpp"

// A number that several threads read and write, each time as a whole.
template <typename T>
class Shared {
    std::atomic<T> value;
public:
    Shared(T v) : value(v) {}
    operator T() const { return value.load(std::memory_order_relaxed); }
    T operator=(T v) { value.store(v, std::memory_order_relaxed); return v; }
    T operator=(const Shared &other) { return *this = (T)other; }
    T operator+=(T v) { return *this = (T)*this + v; }
};

inline bool is_finite(double value) { return __builtin_isfinite(value); }

class Player {
public:
    std::string     name;
    std::atomic_bool quit{false};
    // a stream is closed to open another one: the end of its thread is not the end of the media
    std::atomic_bool switching{false};
    int             ret = -1;

    bool            arib_to_text = false;
    Shared<double>  playback_rate{1.0};
    std::atomic_bool loudnorm{true};

    double          media_duration = 0;
    Shared<double>  anchor_video_offset{0};
    Shared<double>  anchor_video_pts{std::nan("")};
    Shared<double>  prev_video_pts{std::nan("")};
    Shared<double>  anchor_sound_offset{0};
    Shared<double>  anchor_sound_pts{std::nan("")};
    Shared<double>  prev_sound_pts{std::nan("")};

    AVFormatContext *pFormatCtx = NULL;
    // The streams are opened and closed by the reading thread, and by the user interface to change them.
    // `opened` is true while pFormatCtx can be used for that. Both only with the lock.
    std::mutex      format_mutex;
    bool            opened = false;
    // start time of the media (AV_TIME_BASE), 0 when it is not known
    std::atomic<int64_t> start_time{0};
    // a longer wait between two pictures is a jump of the time stamps (seconds)
    double          max_frame_gap = 3600;

    enum sync_source {
        sync_audio,
        sync_timer,
    };
    std::atomic<sync_source> sync_type{sync_audio};
    Shared<int64_t> master_clock_start{AV_NOPTS_VALUE};
    Shared<double>  master_clock_offset{std::nan("")};
    // everything is read and the clock is not set: set it to the next picture
    std::atomic_bool anchor_clock_to_picture{false};

    Shared<int64_t> audio_last_call{AV_NOPTS_VALUE};
    Shared<double>  audio_clock_base{std::nan("")};

    Shared<double>  current_clock{0};

    std::atomic_bool pause{false};
    Shared<int64_t> pause_start{AV_NOPTS_VALUE};
    void setPause(bool value);

    typedef class AudioInfo {
    public:
        enum audio_eof_enum {
            playing,
            input_eof,
            output_eof,
            eof,
        };
        typedef struct AudioParams {
            int freq;
            int channels;
            AVChannelLayout ch_layout;
            enum AVSampleFormat fmt;
            int frame_size;
            int bytes_per_sec;
            int audio_volume_dB;
            bool audio_volume_auto;
            int64_t serial;
        } AudioParams;

        std::atomic_int audioStream{-1};
        std::string     language;
        AVStream        *audio_st = NULL;
        PacketQueue     audioq;
        std::atomic<audio_eof_enum> audio_eof{playing};
        std::atomic_bool audio_fin{false};
        std::shared_ptr<AVCodecContext> audio_ctx;
        AudioParams audio_filter_src = {};

        float           *audio_wav;
        Shared<double>  pts_base{std::nan("")};
        std::mutex      audio_mutex;
        std::condition_variable cond_full;
        std::atomic_ullong read_idx;
        std::atomic_ullong write_idx;

        AVChannelLayout ch_layout;
        int             sample_rate = 48000;
        int             buf_length = sample_rate * 1;

        AudioInfo(Player *parent) : audioq(parent), read_idx(0), write_idx(0) {
            av_channel_layout_default(&ch_layout, 2);
            audio_wav = new float[buf_length*ch_layout.nb_channels];
        }
        ~AudioInfo() {
            delete [] audio_wav;
            av_channel_layout_uninit(&audio_filter_src.ch_layout);
        }
    } AudioInfo;
    AudioInfo audio;

    typedef class SubtitleInfo {
    public:
        std::atomic_int subtitleStream{-1};
        std::string     language;
        std::shared_ptr<AVCodecContext> subtitle_ctx;
        PacketQueue     subtitleq;
        SubtitlePictureQueue subpictq;
        std::atomic<int64_t> subpictq_active_serial{-1};

        SubtitleInfo(Player *parent) : subtitleq(parent), subpictq(parent) {}
    } SubtitleInfo;
    SubtitleInfo subtitle;

    typedef class VideoInfo {
    public:
        std::atomic_int videoStream{-1};
        std::string     language;
        AVStream        *video_st = NULL;
        std::shared_ptr<AVCodecContext> video_ctx;
        PacketQueue     videoq;

        std::atomic_bool video_eof{false};
        std::atomic_bool video_fin{false};
        // a cover picture in a sound file: one picture, nothing to wait for
        bool            still_picture = false;
        int             video_srcwidth = -1;
        int             video_srcheight = -1;
        AVRational      video_SAR = {};
        bool            deinterlace = false;

        Shared<double>  video_clock_start{std::nan("")};
        double          video_clock = std::nan("");

        VideoPicture    pictq[VIDEO_PICTURE_QUEUE_SIZE];
        std::atomic_int pictq_size{0};
        int             pictq_rindex = 0, pictq_windex = 0;
        std::atomic<int64_t> pictq_active_serial{-1};
        std::mutex      pictq_mutex;
        std::condition_variable pictq_cond;

        Shared<double>  frame_last_pts{std::nan("")};
        Shared<double>  frame_last_clock{std::nan("")};
        double          frame_last_tic = std::nan("");
        Shared<double>  frame_pts_offset{0};
        Shared<double>  frame_prev_pts{std::nan("")};

        struct SwsContext *img_convert_ctx = NULL;

        VideoInfo(Player *parent) : videoq(parent) {}
    } VideoInfo;
    VideoInfo video;

    enum seek_type {
        seek_type_none,
        seek_type_byte,
        seek_type_pos,
        seek_type_next,
        seek_type_prev,
    };
    struct SeekRequest {
        seek_type   type;
        int64_t     pos;
        uint64_t    serial;
    };
    // the request that waits or is running. Written only with seek_mutex.
    std::atomic<seek_type> seek_req_type{seek_type_none};
    std::atomic<int64_t> seek_done{AV_NOPTS_VALUE};
    int64_t         seek_pos = AV_NOPTS_VALUE;
    uint64_t        seek_serial = 0;
    std::mutex      seek_mutex;
    void request_seek(seek_type type, int64_t pos);
    SeekRequest get_seek();
    // the request is done, unless another one came in the meantime
    void end_seek(const SeekRequest &request);
    // drops what is decoded or waits to be, after the reading position has moved
    void flush_streams();

    std::thread     parse_thread;
    std::thread     video_thread;
    std::thread     audio_thread;
    std::thread     subtitle_thread;
    std::thread     display_thread;

    void *param = NULL;

    Player();

    int stream_component_open(int stream_index);
    void stream_component_close(int stream_index);
    void join_streams();

    bool Configure_VideoFilter(AVFilterContext **filt_in, AVFilterContext **filt_out, AVFrame *frame, AVFilterGraph *graph);

    int queue_picture(AVFrame *pFrame, double pts);
    double synchronize_video(AVFrame *src_frame, double pts, double framerate);
    VideoPicture *next_picture_queue();
    void wait_pictures_shown();
    void video_display(VideoPicture *vp);
    void destory_pictures();

    double get_master_clock();
    // go on with the clock of the system when there is no (more) sound
    void leave_audio_clock();
    double get_duration();

    double load_sound(float *buffer, int num_packet);
    bool configure_audio_filters(AVFilterContext **filt_in, AVFilterContext **filt_out, AVFilterGraph *graph, const AudioInfo::AudioParams &audio_filter_src);
    void clear_soundbuffer();

    void seek(int64_t pos, int64_t bytepos);
    void seek_chapter(int inc);
    void set_pause(bool pause_state);
    void cycle_channel(int codec_type);
    // with format_mutex
    void stream_cycle_channel(int codec_type);
    void set_playback_rate(double rate);

    void subtitle_display(VideoPicture *vp);

    void Quit();
    bool IsQuit(bool pure = false);
    void Finalize();
};

#endif /* player_base_hpp */
