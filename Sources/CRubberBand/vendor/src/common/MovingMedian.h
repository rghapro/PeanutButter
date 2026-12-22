/* -*- c-basic-offset: 4 indent-tabs-mode: nil -*-  vi:set ts=8 sts=4 sw=4: */

/*
    Rubber Band Library
    An audio time-stretching and pitch-shifting library.
    Copyright 2007-2024 Particular Programs Ltd.

    This program is free software; you can redistribute it and/or
    modify it under the terms of the GNU General Public License as
    published by the Free Software Foundation; either version 2 of the
    License, or (at your option) any later version.  See the file
    COPYING included with this distribution for more information.

    Alternatively, if you have a valid commercial licence for the
    Rubber Band Library obtained by agreement with the copyright
    holders, you may redistribute and/or modify it under the terms
    described in that licence.

    If you wish to distribute code using the Rubber Band Library
    under terms other than those of the GNU General Public License,
    you must obtain a valid commercial licence before doing so.
*/

#ifndef RUBBERBAND_MOVING_MEDIAN_H
#define RUBBERBAND_MOVING_MEDIAN_H

#include "SampleFilter.h"
#include "FixedVector.h"
#include "Allocators.h"
#include "SingleThreadRingBuffer.h"

#include <algorithm>
#include <iostream>

namespace RubberBand
{

/**
 * A median or modal filter implemented using sorting, for continuous
 * values. Pushing a value updates the sorted record, after which you
 * can get() the median.  You can call drop() to drop the oldest value
 * without pushing a new one, for example to drain the filter at the
 * tail of the sequence.
 */
template <typename T>
class MovingMedian : public SampleFilter<T>
{
    static constexpr float fifty = 50.f;
    static constexpr int kInlineMax = 16;
    
public:
    MovingMedian(int filterLength, float percentile = fifty) :
        m_length(filterLength),
        m_ringHead(0),
        m_fill(0),
        m_percentile(percentile)
    {
        if (m_length > kInlineMax) {
            m_heapRing.assign(size_t(m_length), T());
            m_heapSort.assign(size_t(m_length), T());
        } else {
            for (int i = 0; i < kInlineMax; ++i) {
                m_inlineRing[i] = T();
                m_inlineSort[i] = T();
            }
        }
    }

    ~MovingMedian() { }

    MovingMedian(const MovingMedian &) =default;
    MovingMedian &operator=(const MovingMedian &) =default;

    int getSize() const {
        return m_length;
    }

    void setPercentile(float p) {
        m_percentile = p;
    }
    
    void push(T value) {
        if (value != value) {
            std::cerr << "WARNING: MovingMedian: NaN encountered" << std::endl;
            value = T();
        }
        T *ring = ringData();
        if (m_fill == m_length) {
            T toDrop = ring[m_ringHead];
            ring[m_ringHead] = value;
            if (++m_ringHead == m_length) m_ringHead = 0;
            dropAndPut(toDrop, value);
        } else {
            int writeIdx = m_ringHead + m_fill;
            if (writeIdx >= m_length) writeIdx -= m_length;
            ring[writeIdx] = value;
            put(value);
        }
    }

    void drop() {
        if (m_fill > 0) {
            T *ring = ringData();
            T toDrop = ring[m_ringHead];
            if (++m_ringHead == m_length) m_ringHead = 0;
            drop(toDrop);
        }
    }
    
    /** Return the median of the values in the filter currently. If
     *  the median lies between two values, return the first of them.
     */
    T get() const {
        int n = m_fill - 1;
        const T *sorted = sortData();
        if (m_percentile == fifty) { // exact default value
            return sorted[n / 2];
        } else {
            int index = int(floorf(float(n) * m_percentile / 100.f));
            if (index >= m_fill) index = m_fill - 1;
            return sorted[index];
        }
    }

    void reset() {
        m_ringHead = 0;
        v_zero(sortData(), m_length);
        m_fill = 0;
    }

    // Convenience function that applies a given filter to an array
    // in-place. Array has length n. Modifies both the filter and the
    // array.
    //
    static void filter(MovingMedian<T> &f, T *v, int n) {
        f.reset();
        int flen = f.getSize();
        int i = -(flen / 2);
        int j = 0;
        while (i != n) {
            if (j < n) {
                f.push(v[j]);
            } else if (j >= flen) {
                f.drop();
            }
            if (i >= 0) {
                v[i] = f.get();
            }
            ++i;
            ++j;
        }
    }

    // PeanutButter Workstream 1A: Non-destructive fast path for vertical median filter
    // (flen == 10, percentile == 50) using a branchless 27-comparator index-4-of-10
    // selection network across all interior bins, with exact edge parity.
    static void filterTo(MovingMedian<T> &f, const T *const R__ src, T *const R__ dst, int n) {
        if (n <= 0) return;
        const int flen = f.getSize();
        if (flen == 10 && f.m_percentile == fifty && n >= 10) {
            // Left edge: i = 0..3 -> windows src[0 .. i + 5] (lengths 6, 7, 8, 9)
            T tmp[10];
            for (int i = 0; i < 4; ++i) {
                const int len = i + 6;
                for (int k = 0; k < len; ++k) {
                    T val = src[k];
                    if (val != val) val = T();
                    int pos = k;
                    while (pos > 0 && tmp[pos - 1] > val) {
                        tmp[pos] = tmp[pos - 1];
                        --pos;
                    }
                    tmp[pos] = val;
                }
                dst[i] = tmp[(len - 1) / 2];
            }

            // Interior: i = 4 .. n - 6 -> exact 10-element window src[i - 4 .. i + 5],
            // returning sorted index 4 via proven 27-swap branchless network.
            auto cswap = [](T &a, T &b) {
                T lo = (a < b) ? a : b;
                T hi = (a < b) ? b : a;
                a = lo;
                b = hi;
            };
            const int endInterior = n - 5;
            for (int i = 4; i < endInterior; ++i) {
                const T *w = src + (i - 4);
                T x0 = w[0]; if (x0 != x0) x0 = T();
                T x1 = w[1]; if (x1 != x1) x1 = T();
                T x2 = w[2]; if (x2 != x2) x2 = T();
                T x3 = w[3]; if (x3 != x3) x3 = T();
                T x4 = w[4]; if (x4 != x4) x4 = T();
                T x5 = w[5]; if (x5 != x5) x5 = T();
                T x6 = w[6]; if (x6 != x6) x6 = T();
                T x7 = w[7]; if (x7 != x7) x7 = T();
                T x8 = w[8]; if (x8 != x8) x8 = T();
                T x9 = w[9]; if (x9 != x9) x9 = T();

                // Sort (x0..x4) — 9 swaps
                cswap(x0, x1); cswap(x3, x4); cswap(x2, x4);
                cswap(x2, x3); cswap(x0, x3); cswap(x0, x2);
                cswap(x1, x4); cswap(x1, x3); cswap(x1, x2);
                // Sort (x5..x9) — 9 swaps
                cswap(x5, x6); cswap(x8, x9); cswap(x7, x9);
                cswap(x7, x8); cswap(x5, x8); cswap(x5, x7);
                cswap(x6, x9); cswap(x6, x8); cswap(x6, x7);
                // Anti-diagonal pairs -> 5 mins in x0..x4 (all <= index 4)
                cswap(x0, x9); cswap(x1, x8); cswap(x2, x7);
                cswap(x3, x6); cswap(x4, x5);
                // Max of (x0..x4) -> x4 is exact sorted index 4
                cswap(x0, x1); cswap(x2, x3); cswap(x1, x3); cswap(x3, x4);
                dst[i] = x4;
            }

            // Right edge: i = n - 5 .. n - 1 -> windows src[i - 4 .. n - 1] (lengths 9, 8, 7, 6, 5)
            for (int i = endInterior; i < n; ++i) {
                const int start = i - 4;
                const int len = n - start;
                for (int k = 0; k < len; ++k) {
                    T val = src[start + k];
                    if (val != val) val = T();
                    int pos = k;
                    while (pos > 0 && tmp[pos - 1] > val) {
                        tmp[pos] = tmp[pos - 1];
                        --pos;
                    }
                    tmp[pos] = val;
                }
                dst[i] = tmp[(len - 1) / 2];
            }
            return;
        }

        v_copy(dst, src, n);
        filter(f, dst, n);
    }

    // As above but with a vector argument
    //
    static void filter(MovingMedian<T> &mm, std::vector<T> &v) {
        filter(mm, v.data(), v.size());
    }
    
private:
    int m_length;
    int m_ringHead;
    int m_fill;
    float m_percentile;
    T m_inlineRing[kInlineMax];
    T m_inlineSort[kInlineMax];
    std::vector<T> m_heapRing;
    std::vector<T> m_heapSort;

    inline T *ringData() {
        return (m_length <= kInlineMax) ? m_inlineRing : m_heapRing.data();
    }
    inline T *sortData() {
        return (m_length <= kInlineMax) ? m_inlineSort : m_heapSort.data();
    }
    inline const T *sortData() const {
        return (m_length <= kInlineMax) ? m_inlineSort : m_heapSort.data();
    }

    void dropAndPut(const T &toDrop, const T &toPut) {
	// precondition: sorted contains getSize values, one of which is toDrop
	// postcondition: sorted contains getSize values, one of which is toPut
        // (and one instance of toDrop has been removed)

        // This implementation was timed for rather short filters (no
        // longer than maybe 16 items). Two binary searches plus a
        // memmove should be faster for longer ones.
        
        const int n = m_fill;
        T *sorted = sortData();
        int dropIx;
        if (toDrop <= *sorted) {
            // this is quite a common short-circuit in situations
            // where many values can be (the equivalent of) 0
            dropIx = 0;
        } else {
            dropIx = std::lower_bound(sorted, sorted + n, toDrop) - sorted;
        }
        if (toPut > toDrop) {
            int i = dropIx;
            while (i+1 < n) {
                if (sorted[i+1] > toPut) {
                    break;
                }
                sorted[i] = sorted[i+1];
                ++i;
            }
            sorted[i] = toPut;
        } else if (toPut < toDrop) {
            int i = dropIx;
            while (true) {
                if (--i < 0 || sorted[i] < toPut) {
                    break;
                }
                sorted[i+1] = sorted[i];
            }
            sorted[i+1] = toPut;
        }
    }

    void put(const T &toPut) {
	// precondition: sorted contains m_fill values, m_fill < m_length,
	// packed at the start
	// postcondition: m_fill is incremented, sorted contains m_fill values,
        // packed at the start, one of which is toPut
        int n = m_fill;
        T *sorted = sortData();
        int putIx = std::lower_bound(sorted, sorted + n, toPut) - sorted;
        if (putIx < n) {
            v_move(sorted + putIx + 1, sorted + putIx, n - putIx);
        }
        sorted[putIx] = toPut;
        ++m_fill;
    }

    void drop(const T &toDrop) {
	// precondition: sorted contains m_fill values, m_fill > 0, <= m_length,
	// packed at the start, one of which is toDrop
	// postcondition: m_fill decremented, sorted contains m_fill values,
        // packed at the start, none of which is toDrop
        int n = m_fill;
        T *sorted = sortData();
        int dropIx = std::lower_bound(sorted, sorted + n, toDrop) - sorted;
        if (dropIx < n - 1) {
            v_move(sorted + dropIx, sorted + dropIx + 1, n - dropIx - 1);
        }
        --m_fill;
    }

};

// PeanutButter Workstream 1A: Contiguous planar MovingMedianStack with
// branchless sorting networks (filterLength == 9 and 7), exact warmup parity,
// and NaN->0 sanitization.
template <typename T>
class MovingMedianStack
{
public:
    MovingMedianStack(int nfilters, int size) :
        m_nfilters(nfilters),
        m_size(size),
        m_writeRow(0),
        m_fill(0),
        m_ring(size_t(nfilters) * size_t(size), T()),
        m_perFilterFill(size_t(nfilters), 0),
        m_perFilterWrite(size_t(nfilters), 0)
    {
    }

    ~MovingMedianStack() {
    }

    int getSize() const {
        return m_size;
    }

    // Batch push+get across all nfilters bins (hot path for BinClassifier::classify).
    void pushAndGetRow(const T *const R__ input, T *const R__ output) {
        const int n = m_nfilters;
        const int sz = m_size;
        if (n <= 0 || sz <= 0) return;

        T *const R__ dstRow = m_ring.data() + size_t(m_writeRow) * size_t(n);
        for (int i = 0; i < n; ++i) {
            T v = input[i];
            if (v != v) v = T();
            dstRow[i] = v;
        }

        if (++m_writeRow == sz) m_writeRow = 0;
        if (m_fill < sz) ++m_fill;

        if (m_fill < sz) {
            // Exact warmup parity with upstream MovingMedian::get(): index (m_fill - 1) / 2.
            const int fill = m_fill;
            const int mid = (fill - 1) / 2;
            const T *const ringBase = m_ring.data();
            if (fill <= 16) {
                T tmp[16];
                for (int i = 0; i < n; ++i) {
                    for (int r = 0; r < fill; ++r) {
                        T val = ringBase[size_t(r) * size_t(n) + size_t(i)];
                        int k = r;
                        while (k > 0 && tmp[k - 1] > val) {
                            tmp[k] = tmp[k - 1];
                            --k;
                        }
                        tmp[k] = val;
                    }
                    output[i] = tmp[mid];
                }
            } else {
                std::vector<T> tmp(static_cast<size_t>(fill));
                for (int i = 0; i < n; ++i) {
                    for (int r = 0; r < fill; ++r) {
                        tmp[size_t(r)] = ringBase[size_t(r) * size_t(n) + size_t(i)];
                    }
                    std::nth_element(tmp.begin(), tmp.begin() + mid, tmp.end());
                    output[i] = tmp[size_t(mid)];
                }
            }
            return;
        }

        const T *const ringBase = m_ring.data();
        if (sz == 9) {
            const T *const R__ r0 = ringBase + size_t(0) * size_t(n);
            const T *const R__ r1 = ringBase + size_t(1) * size_t(n);
            const T *const R__ r2 = ringBase + size_t(2) * size_t(n);
            const T *const R__ r3 = ringBase + size_t(3) * size_t(n);
            const T *const R__ r4 = ringBase + size_t(4) * size_t(n);
            const T *const R__ r5 = ringBase + size_t(5) * size_t(n);
            const T *const R__ r6 = ringBase + size_t(6) * size_t(n);
            const T *const R__ r7 = ringBase + size_t(7) * size_t(n);
            const T *const R__ r8 = ringBase + size_t(8) * size_t(n);

            for (int i = 0; i < n; ++i) {
                T x0 = r0[i], x1 = r1[i], x2 = r2[i];
                T x3 = r3[i], x4 = r4[i], x5 = r5[i];
                T x6 = r6[i], x7 = r7[i], x8 = r8[i];

                // Optimal 19-comparator branchless median-of-9 network (median in x4)
                cmpSwap(x1, x2); cmpSwap(x4, x5); cmpSwap(x7, x8);
                cmpSwap(x0, x1); cmpSwap(x3, x4); cmpSwap(x6, x7);
                cmpSwap(x1, x2); cmpSwap(x4, x5); cmpSwap(x7, x8);
                cmpSwap(x0, x3); cmpSwap(x3, x6);
                cmpSwap(x5, x8); cmpSwap(x2, x5);
                cmpSwap(x1, x4); cmpSwap(x4, x7); cmpSwap(x1, x4);
                cmpSwap(x2, x4); cmpSwap(x4, x6); cmpSwap(x2, x4);
                output[i] = x4;
            }
        } else if (sz == 7) {
            const T *const R__ r0 = ringBase + size_t(0) * size_t(n);
            const T *const R__ r1 = ringBase + size_t(1) * size_t(n);
            const T *const R__ r2 = ringBase + size_t(2) * size_t(n);
            const T *const R__ r3 = ringBase + size_t(3) * size_t(n);
            const T *const R__ r4 = ringBase + size_t(4) * size_t(n);
            const T *const R__ r5 = ringBase + size_t(5) * size_t(n);
            const T *const R__ r6 = ringBase + size_t(6) * size_t(n);

            for (int i = 0; i < n; ++i) {
                T x0 = r0[i], x1 = r1[i], x2 = r2[i], x3 = r3[i];
                T x4 = r4[i], x5 = r5[i], x6 = r6[i];

                // Optimal 13-comparator branchless median-of-7 network (median in x3)
                cmpSwap(x0, x5); cmpSwap(x0, x3); cmpSwap(x1, x6);
                cmpSwap(x2, x4); cmpSwap(x0, x1); cmpSwap(x3, x5);
                cmpSwap(x2, x6); cmpSwap(x2, x3); cmpSwap(x3, x6);
                cmpSwap(x4, x5); cmpSwap(x1, x4); cmpSwap(x1, x3);
                cmpSwap(x3, x4);
                output[i] = x3;
            }
        } else {
            const int mid = (sz - 1) / 2;
            std::vector<T> tmp(static_cast<size_t>(sz));
            for (int i = 0; i < n; ++i) {
                for (int r = 0; r < sz; ++r) {
                    tmp[size_t(r)] = ringBase[size_t(r) * size_t(n) + size_t(i)];
                }
                std::nth_element(tmp.begin(), tmp.begin() + mid, tmp.end());
                output[i] = tmp[size_t(mid)];
            }
        }
    }

    // Legacy single-filter API preserved for compatibility
    void push(int filter, T value) {
        if (value != value) value = T();
        int row = m_perFilterWrite[size_t(filter)];
        m_ring[size_t(row) * size_t(m_nfilters) + size_t(filter)] = value;
        if (++row == m_size) row = 0;
        m_perFilterWrite[size_t(filter)] = row;
        if (m_perFilterFill[size_t(filter)] < m_size) {
            ++m_perFilterFill[size_t(filter)];
        }
    }

    T get(int filter) const {
        const int fill = m_perFilterFill[size_t(filter)];
        if (fill <= 0) return T();
        const int mid = (fill - 1) / 2;
        std::vector<T> tmp(static_cast<size_t>(fill));
        for (int r = 0; r < fill; ++r) {
            tmp[size_t(r)] = m_ring[size_t(r) * size_t(m_nfilters) + size_t(filter)];
        }
        std::nth_element(tmp.begin(), tmp.begin() + mid, tmp.end());
        return tmp[size_t(mid)];
    }

    void reset() {
        m_writeRow = 0;
        m_fill = 0;
        std::fill(m_ring.begin(), m_ring.end(), T());
        std::fill(m_perFilterFill.begin(), m_perFilterFill.end(), 0);
        std::fill(m_perFilterWrite.begin(), m_perFilterWrite.end(), 0);
    }
    
private:
    static inline void cmpSwap(T &a, T &b) {
        T lo = (a < b) ? a : b;
        T hi = (a < b) ? b : a;
        a = lo;
        b = hi;
    }

    int m_nfilters;
    int m_size;
    int m_writeRow;
    int m_fill;
    std::vector<T> m_ring;
    std::vector<int> m_perFilterFill;
    std::vector<int> m_perFilterWrite;
};

}

#endif

